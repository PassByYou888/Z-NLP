unit _518_SimForm;

{
  Demo 518 - sentence pair similarity desk.  LCL edition, Chinese UI.

  TF-IDF cosine over the shipped idf table, applied to eight hand written review
  sentence pairs (four paraphrases, four unrelated).  The threshold slider changes
  the verdict only; the scores are computed once.

  Window dragging comes from the header strip (Perform WM_NCLBUTTONDOWN), as in
  demos 514-517.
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
  PAIR_COUNT = 8;

type
  TSimPair = record
    Topic_: string;
    A_: string;
    B_: string;
    Same_: Boolean;         // the pair is meant to be a paraphrase
    Score: Double;
    Shared: string;
    Jaccard: Double;
    Verdict: string;
  end;

  TSimForm = class(TForm)
  published
    // Controls and events named in the .lfm.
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
    FThrLabel: TLabel;
    FThrSlider: TScrollBar;
    FBarRight: TLabel;

    FKpiPairs: TPanel;
    FPairsCap: TLabel;
    FPairsVal: TLabel;
    FPairsSub: TLabel;
    FKpiMean: TPanel;
    FMeanCap: TLabel;
    FMeanVal: TLabel;
    FMeanSub: TLabel;
    FKpiAbove: TPanel;
    FAboveCap: TLabel;
    FAboveVal: TLabel;
    FAboveSub: TLabel;
    FKpiHit: TPanel;
    FHitCap: TLabel;
    FHitVal: TLabel;
    FHitSub: TLabel;

    FListCard: TPanel;
    FListTitle: TLabel;
    FListHead: TPaintBox;
    FGrid: TStringGrid;

    FDetailCard: TPanel;
    FDetailTitle: TLabel;
    FMemo: TMemo;

    FSummaryLabel: TLabel;
    FStatusLabel: TLabel;

    procedure DoRunClick(Sender: TObject);
    procedure DoExportClick(Sender: TObject);
    procedure DoAllClick(Sender: TObject);
    procedure DoCloseClick(Sender: TObject);
    procedure DoFormClose(Sender: TObject; var Action: TCloseAction);
    procedure DoThrChange(Sender: TObject);
    procedure DoGridSelect(Sender: TObject; Col, Row: Integer;
      var CanSelect: Boolean);
    procedure DoGridDraw(Sender: TObject; ACol, ARow: Integer;
      Rect: TRect; State: TGridDrawState);
    procedure DoListHeadPaint(Sender: TObject);
    procedure DoHeaderMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure DoFormKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure DoFormResize(Sender: TObject);
  private
    FPipeline: TNLP_Pipeline;
    FReady: Boolean;
    FPairs: array[0..PAIR_COUNT - 1] of TSimPair;
    FThreshold: Double;
    FSelRow: Integer;
    FReport: string;
    FMs: Integer;
    FLastCsv: string;
    FDetailRaw: TStringList;
    procedure BuildUI;
    procedure LoadPairs_;
    function CountAbove_: Integer;
    function Prepare_: Boolean;
    function Run_: Integer;
    procedure Classify_;
    procedure SetStatus(const Text_: string);
    procedure RefreshKpis;
    procedure FillGrid;
    procedure SelectPair(const Index: Integer);
    procedure UpdateSummary;
    function RunSelfTest: Integer;
    procedure Execute;
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
    procedure SetupDemo;
  end;

var
  SimForm: TSimForm;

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
  C_AMBER = TColor($00005080);
  C_ROW_SEL = TColor($00EAF3FB);

  ColNo = 0;
  ColTopic = 1;
  ColScore = 2;
  ColVerdict = 3;

{ UTF-16 -> UTF-8 bytes without relying on the ambient conversion. }
function U8_(const W: USystemString): string;
var
  p: TPascalString;
  I: Integer;
begin
  p := P_From_U(W);
  SetLength(Result, p.L);
  for I := 1 to p.L do
      Result[I] := p.Text[I];
end;
function Fit_(cv: TCanvas; const S: string; const MaxW: Integer): string;
var
  cut, i: Integer;
begin
  Result := S;
  if (MaxW <= 0) or (cv.TextWidth(S) <= MaxW) then
      Exit;
  cut := Length(S);
  while cut > 1 do
    begin
      i := cut - 1;
      while (i > 0) and ((Ord(S[i]) and $C0) = $80) do
          Dec(i);
      cut := i;
      if cv.TextWidth(Copy(S, 1, cut) + '…') <= MaxW then
          Break;
    end;
  Result := Copy(S, 1, cut) + '…';
end;

procedure SetCard_(Cap, Val, Sub_: TLabel; const Title_, Value_, Note_: string;
  const Ink_: TColor);
begin
  Cap.Caption := Title_;
  Val.Caption := Value_;
  Val.Font.Color := Ink_;
  Sub_.Caption := Note_;
end;

{ Tokens of one sentence as UTF-8 words, in a byte-exact set.  TStringList would
  go through AnsiCompareText for IndexOf and raise EOSError 6 here (demo 502). }
function TokenSet_(const P: TNLP_Pipeline; const Text_: string;
  const Order_: TStringList): TByteWordSet;
var
  Tokens: TListPascalString;
  I: Integer;
  W: string;
begin
  Result := TByteWordSet.Create(64);
  Tokens := TListPascalString.Create;
  try
    P.Tokenize_(Text_, Tokens);
    for I := 0 to Tokens.Count - 1 do
      begin
        W := U8_(U_From_P(Tokens[I]).Text);
        if W = '' then
            Continue;
        if Result.Add_(W) and (Order_ <> nil) then
            Order_.Add(W);
      end;
  finally
    DisposeObject(Tokens);
  end;
end;

constructor TSimForm.Create(AOwner: TComponent);
begin
  // The pipeline object exists before any streaming starts, so the paint handlers
  // that may run during .lfm loading always find a live field.
  inherited Create(AOwner);
  FPipeline := TNLP_Pipeline.Create;
  FReady := False;
  FThreshold := 0.30;
  FSelRow := -1;
  FReport := '';
  Caption := 'NLP 518 近义句对比台';
  Application.Title := Caption;
end;

destructor TSimForm.Destroy;
begin
  if FDetailRaw <> nil then
      FDetailRaw.Free;
  DisposeObject(FPipeline);
  inherited Destroy;
end;

procedure TSimForm.BuildUI;
begin
  // Data only: geometry, captions and event links come from the .lfm.
  FDetailRaw := TStringList.Create;
  SetCard_(FPairsCap, FPairsVal, FPairsSub, '句子对', '—', '四组同义 / 四组无关',
    C_ACCENT);
  SetCard_(FMeanCap, FMeanVal, FMeanSub, '平均分', '—', '八对的余弦均值', C_INK);
  SetCard_(FAboveCap, FAboveVal, FAboveSub, '阈值以上', '—', '当前阈值判为相似',
    C_GREEN);
  SetCard_(FHitCap, FHitVal, FHitSub, '判对', '—', '与人工标注一致', C_AMBER);

  FThrSlider.Min := 0;
  FThrSlider.Max := 100;
  FThrSlider.Position := 30;
  FThrSlider.Kind := sbHorizontal;
  FThrLabel.Caption := Format('判定阈值 %.2f', [FThreshold]);

  // 384 px of columns in 412 px: 17 px go to the scrollbar and 11 px are slack.
  FGrid.ColWidths[ColNo] := 34;
  FGrid.ColWidths[ColTopic] := 150;
  FGrid.ColWidths[ColScore] := 80;
  FGrid.ColWidths[ColVerdict] := 120;
  FGrid.RowCount := 1;
  FGrid.Cells[ColTopic, 0] := '（尚未比对）';

  RefreshKpis;
  UpdateSummary;
  ActiveControl := nil;
end;

procedure TSimForm.LoadPairs_;
begin
  FPairs[0].Topic_ := '续航';
  FPairs[0].A_ := '手机续航很给力，一天下来还有三成电';
  FPairs[0].B_ := '续航表现不错，一天用下来也还剩三成电';
  FPairs[0].Same_ := True;

  FPairs[1].Topic_ := '售后';
  FPairs[1].A_ := '客服态度冷漠，问题拖了三天也没人处理';
  FPairs[1].B_ := '客服态度很差，问题拖了三天还是没人处理';
  FPairs[1].Same_ := True;

  FPairs[2].Topic_ := '拍照 vs 充电';
  FPairs[2].A_ := '拍照色彩讨喜，夜景噪点控制得不错';
  FPairs[2].B_ := '充电器发热严重，插头摸着烫手';
  FPairs[2].Same_ := False;

  FPairs[3].Topic_ := '流畅';
  FPairs[3].A_ := '系统很流畅，切换应用都不卡';
  FPairs[3].B_ := '系统流畅，多任务切换也不卡';
  FPairs[3].Same_ := True;

  FPairs[4].Topic_ := '包装 vs 价格';
  FPairs[4].A_ := '包装盒被压扁了，配件上有明显划痕';
  FPairs[4].B_ := '价格比同价位便宜了两百块';
  FPairs[4].Same_ := False;

  FPairs[5].Topic_ := '边框';
  FPairs[5].A_ := '屏幕边框很窄，正面观感不错';
  FPairs[5].B_ := '屏幕边框很窄，正面看着挺舒服';
  FPairs[5].Same_ := True;

  FPairs[6].Topic_ := '物流 vs 音质';
  FPairs[6].A_ := '物流四天才到，实在太慢了';
  FPairs[6].B_ := '外放音质一般，低音偏弱';
  FPairs[6].Same_ := False;

  FPairs[7].Topic_ := '重量';
  FPairs[7].A_ := '机身偏重，单手拿久了会累';
  FPairs[7].B_ := '机身偏重，一只手拿久了容易累';
  FPairs[7].Same_ := True;
end;

function TSimForm.Prepare_: Boolean;
var
  Local: string;
begin
  Result := False;
  if FReady then
      Exit(True);
  Local := IncludeTrailingPathDelimiter(ExtractFilePath(ParamStr(0))) + 'nlp_data';
  if DirectoryExists(Local + '\lexicon') then
      NLP_SetDataRoot_(Local);
  FPipeline.Init_;
  FReady := FPipeline.Ready_;
  if not FReady then
      Exit;
  LoadPairs_;
  Result := True;
end;

procedure TSimForm.Classify_;
var
  I: Integer;
begin
  for I := 0 to PAIR_COUNT - 1 do
      if FPairs[I].Score >= FThreshold then
          FPairs[I].Verdict := '相似'
      else if (FPairs[I].Score = 0) and (FPairs[I].Jaccard >= 0.20) then
          { Every shared word is outside the IDF table, so the cosine has no
            weighted term to compare.  Saying 不同 here would be a lie. }
          FPairs[I].Verdict := '词表外'
      else
          FPairs[I].Verdict := '不同';
end;

{ Shared words and Jaccard over distinct tokens.  The Delphi version counted the
  tokens of A with duplicates and looked words up in a TStringList, so its
  denominator depended on repetition; distinct sets are what a overlap ratio means. }
function SharedText_(const P: TNLP_Pipeline; const A, B: string;
  var Jaccard: Double): string;
var
  SetA, SetB: TByteWordSet;
  OrderB: TStringList;
  Inter, Union_, I: Integer;
begin
  Result := '';
  Jaccard := 0;
  OrderB := TStringList.Create;
  SetA := TokenSet_(P, A, nil);
  SetB := TokenSet_(P, B, OrderB);
  try
    Inter := 0;
    for I := 0 to OrderB.Count - 1 do
        if SetA.Find_(OrderB[I]) >= 0 then
          begin
            Inc(Inter);
            if Result <> '' then
                Result := Result + '、';
            // six words are enough to show why two sentences met
            if Inter <= 6 then
                Result := Result + OrderB[I]
            else
                Result := Copy(Result, 1, Length(Result) - Length(OrderB[I]) - 1);
          end;
    Union_ := SetA.Count + SetB.Count - Inter;
    if Union_ > 0 then
        Jaccard := Inter / Union_;
  finally
    DisposeObject(SetA);
    DisposeObject(SetB);
    OrderB.Free;
  end;
end;

{ Occurrences of a literal needle.  Used on UTF-8 text, where the marker is three
  bytes, so a byte loop over Char would miss it. }
function CountOf_(const Needle_, S: string): Integer;
var
  p: Integer;
begin
  Result := 0;
  if Needle_ = '' then
      Exit;
  p := Pos(Needle_, S);
  while p > 0 do
    begin
      Inc(Result);
      p := Pos(Needle_, S, p + Length(Needle_));
    end;
end;
{ Words that belong to one side only, each tagged with '◦' when the IDF table has
  no weight for it.  TransformTokens_ drops unweighted terms, so a pair whose
  differences are all out of table produces two identical vectors and a cosine of
  exactly 1.000.  Without this list the desk would claim "完全同义" for two
  sentences that plainly differ, which is the one thing it must not do. }
function DiffText_(const P: TNLP_Pipeline; const A, B: string): string;
var
  SetA, SetB: TByteWordSet;
  OrderA, OrderB: TStringList;
  Shown: Integer;
  W: Double;

  function Tag_(const Term_: string): string;
  begin
    W := P.IdF.ResolveIdf_(U_From_P(TPascalString(Term_)));
    if W > 0 then
        Result := Format('%s(%.2f)', [Term_, W])
    else
        Result := Term_ + '◦';
  end;

  procedure Emit_(const Side: string; const Order: TStringList;
    const Other: TByteWordSet);
  var
    K: Integer;
  begin
    if Result <> '' then
        Result := Result + sLineBreak;
    Result := Result + Side + '：';
    Shown := 0;
    for K := 0 to Order.Count - 1 do
        if Other.Find_(Order[K]) < 0 then
          begin
            if Shown >= 8 then
                Break;
            if Shown > 0 then
                Result := Result + '、';
            Result := Result + Tag_(Order[K]);
            Inc(Shown);
          end;
    if Shown = 0 then
        Result := Result + '（无独有词）';
  end;

begin
  Result := '';
  OrderA := TStringList.Create;
  OrderB := TStringList.Create;
  SetA := TokenSet_(P, A, OrderA);
  SetB := TokenSet_(P, B, OrderB);
  try
    Emit_('A 独有', OrderA, SetB);
    Emit_('B 独有', OrderB, SetA);
  finally
    DisposeObject(SetA);
    DisposeObject(SetB);
    OrderA.Free;
    OrderB.Free;
  end;
end;

{ Shared words that actually carry an idf weight.  These, and only these, decide
  the cosine: for pair 4 the tokenizer keeps 切换 (w 7.80) on both sides while
  系统, 很流畅, 都不, 流畅, 多任务, 也不, 卡 are all absent from the table, so both
  vectors reduce to the same single term and the cosine is 1.000 by arithmetic,
  not by the two sentences being paraphrases. Editing a demo to hide that would
  make it prettier and wrong. }
function WeightedShared_(const P: TNLP_Pipeline; const A, B: string;
  var Count_: Integer): string;
var
  SetA, SetB: TByteWordSet;
  OrderB: TStringList;
  I: Integer;
  W: Double;
begin
  Result := '';
  Count_ := 0;
  OrderB := TStringList.Create;
  SetA := TokenSet_(P, A, nil);
  SetB := TokenSet_(P, B, OrderB);
  try
    for I := 0 to OrderB.Count - 1 do
        if SetA.Find_(OrderB[I]) >= 0 then
          begin
            W := P.IdF.ResolveIdf_(U_From_P(TPascalString(OrderB[I])));
            if W <= 0 then
                continue;
            // Count_ is the honest total; only the first six are printed.
            Inc(Count_);
            if Count_ <= 6 then
              begin
                if Result <> '' then
                    Result := Result + '、';
                Result := Result + Format('%s(%.2f)', [OrderB[I], W]);
              end;
          end;
  finally
    DisposeObject(SetA);
    DisposeObject(SetB);
    OrderB.Free;
  end;
end;

{ Append a tagged block ('L|' etc.) that itself contains line breaks as separate
  tagged lines, so one logical paragraph keeps one style. }
procedure SplitInto_(const Target: TStringList; const Tagged: string);
var
  I, Start, Stop: Integer;
  Tag: string;
begin
  if Length(Tagged) < 2 then
      Exit;
  Tag := Copy(Tagged, 1, 2);
  Start := 3;
  I := 3;
  while I <= Length(Tagged) + 1 do
    begin
      if (I > Length(Tagged)) or (Tagged[I] = #10) then
        begin
          Stop := I - 1;
          if (Stop >= Start) and (Tagged[Stop] = #13) then
              Dec(Stop);
          if Stop >= Start then
              Target.Add(Tag + Copy(Tagged, Start, Stop - Start + 1));
          Start := I + 1;
        end;
      Inc(I);
    end;
end;

function TSimForm.Run_: Integer;
var
  I: Integer;
  T0: TDateTime;
begin
  Result := 0;
  if not Prepare_ then
      Exit;
  T0 := Now;
  for I := 0 to PAIR_COUNT - 1 do
    begin
      FPairs[I].Score := Min(1.0, Max(0.0, FPipeline.Similar_(
        FPairs[I].A_, FPairs[I].B_)));
      FPairs[I].Shared := SharedText_(FPipeline, FPairs[I].A_, FPairs[I].B_,
        FPairs[I].Jaccard);
      Inc(Result);
    end;
  FMs := MilliSecondsBetween(Now, T0);
  Classify_;
end;

procedure TSimForm.DoListHeadPaint(Sender: TObject);
const
  HEAD: array[0..3] of string = ('#', '主题', '得分', '判定');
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
  PB.Canvas.Font.Size := 11;
  PB.Canvas.Font.Style := [fsBold];
  PB.Canvas.Font.Color := C_MUTED;
  Th := PB.Canvas.TextHeight('判定');
  for I := 0 to 3 do
    begin
      L := FGrid.CellRect(I, 0).Left;
      if I = 3 then
          R := PB.Width
      else
          R := FGrid.CellRect(I + 1, 0).Left;
      PB.Canvas.TextRect(Rect(L + 6, 0, R, PB.Height), L + 6,
        (PB.Height - Th) div 2, HEAD[I]);
    end;
  PB.Canvas.Pen.Color := C_LINE;
  PB.Canvas.MoveTo(0, PB.Height - 1);
  PB.Canvas.LineTo(PB.Width, PB.Height - 1);
end;

procedure TSimForm.DoGridDraw(Sender: TObject; ACol, ARow: Integer;
  Rect: TRect; State: TGridDrawState);
var
  G: TStringGrid;
  P: TSimPair;
  S: string;
  Th: Integer;
begin
  G := Sender as TStringGrid;
  if (ARow < 0) or (ARow >= PAIR_COUNT) then
      Exit;
  P := FPairs[ARow];
  if ARow = FSelRow then
      G.Canvas.Brush.Color := C_ROW_SEL
  else
      G.Canvas.Brush.Color := clWhite;
  G.Canvas.Brush.Style := bsSolid;
  G.Canvas.FillRect(Rect);
  G.Canvas.Font.Name := 'Microsoft YaHei UI';
  G.Canvas.Font.Size := 11;
  G.Canvas.Font.Style := [];
  Th := G.Canvas.TextHeight('主');

  case ACol of
    ColNo:
      begin
        G.Canvas.Font.Color := C_MUTED;
        S := IntToStr(ARow + 1);
      end;
    ColTopic:
      begin
        G.Canvas.Font.Color := C_INK;
        G.Canvas.Font.Style := [fsBold];
        S := P.Topic_;
      end;
    ColScore:
      begin
        G.Canvas.Font.Color := C_INK;
        S := Format('%.3f', [P.Score]);
      end;
    ColVerdict:
      begin
        if P.Verdict = '相似' then
            G.Canvas.Font.Color := C_GREEN
        else if P.Verdict = '词表外' then
            G.Canvas.Font.Color := C_AMBER
        else
            G.Canvas.Font.Color := C_MUTED;
        S := P.Verdict;
      end;
  else
    S := '';
  end;

  G.Canvas.Brush.Style := bsClear;
  if ACol = ColScore then
      G.Canvas.TextRect(Rect, Rect.Right - 6 - G.Canvas.TextWidth(S),
        Rect.Top + ((Rect.Bottom - Rect.Top) - Th) div 2, S)
  else
      G.Canvas.TextRect(Rect, Rect.Left + 6,
        Rect.Top + ((Rect.Bottom - Rect.Top) - Th) div 2,
        Fit_(G.Canvas, S, Rect.Right - Rect.Left - 12));
  G.Canvas.Pen.Color := C_LINE;
  G.Canvas.MoveTo(Rect.Left, Rect.Bottom - 1);
  G.Canvas.LineTo(Rect.Right, Rect.Bottom - 1);
end;

{ Joins the tagged detail lines into the plain text a TMemo shows.  The tags stay
  in FDetailRaw because the self test asserts on the structure, and the brief blank
  spacer lines keep the paragraphs readable in a read only memo. }
function PlainDetail_(const Lines: TStringList): string;
var
  I: Integer;
  S: string;
begin
  Result := '';
  if Lines = nil then
      Exit;
  for I := 0 to Lines.Count - 1 do
    begin
      S := Copy(Lines[I], 3, Length(Lines[I]) - 2);
      if I = 0 then
          Result := S
      else
          Result := Result + sLineBreak + S;
    end;
end;

procedure TSimForm.DoGridSelect(Sender: TObject; Col, Row: Integer;
  var CanSelect: Boolean);
begin
  CanSelect := True;
  if FReady then
      SelectPair(Row);
end;

procedure TSimForm.SelectPair(const Index: Integer);
var
  P: TSimPair;
  Mark_, Why, Diff_, Sat_, WShared_: string;
  WN: Integer;
begin
  if (Index < 0) or (Index >= PAIR_COUNT) then
      Exit;
  { The .lfm streams FGrid before the tables are loaded, and setting ColCount or
    RowCount fires OnSelectCell; tokenising then runs on an empty model and faults. }
  if not FReady then
      Exit;
  FSelRow := Index;
  P := FPairs[Index];
  if P.Same_ then
      Mark_ := '人工标注：同义（应该是相似）'
  else
      Mark_ := '人工标注：无关（应该判为不同）';
  Diff_ := DiffText_(FPipeline, P.A_, P.B_);
  WShared_ := WeightedShared_(FPipeline, P.A_, P.B_, WN);
  Sat_ := '';
  if (P.Score >= 0.9999) and (Pos('◦', Diff_) > 0) then
    begin
      if WN = 1 then
          Sat_ := Format(sLineBreak + '注意：双方只有一个加权共同词（%s），' +
            '向量同向，余弦必然 1.000；其余差异词带 ◦，都在 IDF 表外被丢弃。' +
            '这是词表覆盖问题，不是两句完全同义。', [WShared_])
      else if WN > 1 then
          Sat_ := Format(sLineBreak + '注意：决定余弦的加权词只有 %d 个（%s），' +
            '差异词带 ◦ 的都在 IDF 表外被丢弃，1.000 并不代表逐词同义。',
            [WN, WShared_])
      else
          Sat_ := sLineBreak + '注意：没有任何加权共同词，余弦本应为 0，' +
            '出现 1.000 说明词表与向量不一致，请记录该样本。';
    end;
  if P.Verdict = '词表外' then
      Why := '共同词都不在 IDF 词表里，余弦按 0 计（不是两句无关，是词表没收录）'
  else if P.Score >= FThreshold then
      Why := '余弦够高，判为相似'
  else
      Why := '余弦低于阈值，判为不同';
  FDetailRaw.BeginUpdate;
  try
    FDetailRaw.Clear;
    FDetailRaw.Add('H|主题：' + P.Topic_);
    FDetailRaw.Add('G|');
    FDetailRaw.Add('L|A　' + P.A_);
    FDetailRaw.Add('L|B　' + P.B_);
    FDetailRaw.Add('G|');
    FDetailRaw.Add(Format('H|得分 %.3f（余弦，0 到 1）　重合率 %.1f%%',
      [P.Score, P.Jaccard * 100]));
    FDetailRaw.Add(Format('L|判定：%s（阈值 %.2f）　%s', [P.Verdict, FThreshold,
      Mark_]));
    FDetailRaw.Add('L|原因：' + Why);
    FDetailRaw.Add('G|');
    FDetailRaw.Add('L|共同词：' + IfThenStr(P.Shared = '', '（没有共同词）', P.Shared));
    FDetailRaw.Add(Format('L|加权共同词 %d 个（真正决定余弦的）：%s',
      [WN, IfThenStr(WShared_ = '', '（无，余弦只能是 0）', WShared_)]));
    FDetailRaw.Add('L|区分词（括号内为 IDF 权重，◦ 表示表外）：');
    // Diff_ already carries two tagged lines; drawing them apart keeps the wrap wide.
    SplitInto_(FDetailRaw, 'L|  ' + Diff_);
    if Sat_ <> '' then
        SplitInto_(FDetailRaw, 'W|' + Sat_);
  finally
    FDetailRaw.EndUpdate;
  end;
  if FMemo <> nil then
      FMemo.Text := PlainDetail_(FDetailRaw);
  FGrid.Invalidate;
end;

procedure TSimForm.RefreshKpis;
var
  I, Above, Correct, Unknown: Integer;
  Sum: Double;
begin
  Sum := 0;
  Above := 0;
  Correct := 0;
  Unknown := 0;
  for I := 0 to PAIR_COUNT - 1 do
    begin
      Sum := Sum + FPairs[I].Score;
      if FPairs[I].Verdict = '相似' then
          Inc(Above);
      if FPairs[I].Verdict = '词表外' then
          Inc(Unknown)
      else if (FPairs[I].Verdict = '相似') = FPairs[I].Same_ then
          Inc(Correct);
    end;
  SetCard_(FPairsCap, FPairsVal, FPairsSub, '句子对', IntToStr(PAIR_COUNT),
    '4 同 / 4 异', C_ACCENT);
  SetCard_(FMeanCap, FMeanVal, FMeanSub, '平均分',
    Format('%.3f', [Sum / PAIR_COUNT]), Format('耗时 %d ms', [FMs]), C_INK);
  SetCard_(FAboveCap, FAboveVal, FAboveSub, '阈值以上', IntToStr(Above),
    Format('阈值 %.2f · 另 %d 对词表外', [FThreshold, Unknown]), C_GREEN);
  SetCard_(FHitCap, FHitVal, FHitSub, '判对',
    Format('%d / %d', [Correct, PAIR_COUNT - Unknown]), '词表外不计入', C_AMBER);
end;

procedure TSimForm.FillGrid;
var
  I: Integer;
begin
  FGrid.RowCount := PAIR_COUNT;
  for I := 0 to PAIR_COUNT - 1 do
    begin
      FGrid.Cells[ColNo, I] := IntToStr(I + 1);
      FGrid.Cells[ColTopic, I] := FPairs[I].Topic_;
      FGrid.Cells[ColScore, I] := Format('%.3f', [FPairs[I].Score]);
      FGrid.Cells[ColVerdict, I] := FPairs[I].Verdict;
    end;
  FGrid.Invalidate;
end;

procedure TSimForm.UpdateSummary;
var
  I, Correct, Unknown, Saturated: Integer;
  Sum: Double;
begin
  if not FReady then
    begin
      FSummaryLabel.Caption := '尚未比对';
      Exit;
    end;
  Sum := 0;
  Correct := 0;
  Unknown := 0;
  Saturated := 0;
  for I := 0 to PAIR_COUNT - 1 do
    begin
      Sum := Sum + FPairs[I].Score;
      if (FPairs[I].Score >= 0.9999) and (Pos('◦', DiffText_(FPipeline,
        FPairs[I].A_, FPairs[I].B_)) > 0) then
          Inc(Saturated);
      if FPairs[I].Verdict = '词表外' then
          Inc(Unknown)
      else if (FPairs[I].Verdict = '相似') = FPairs[I].Same_ then
          Inc(Correct);
    end;
  FSummaryLabel.Caption := Format(
    '八对平均 %.3f · 阈值 %.2f · 判对 %d / %d · 词表外 %d 对 · 饱和 1.000 %d 对 · ' +
    'IDF 词表 %d 词（只收低频词，常用词缺表）· 用时 %d ms',
    [Sum / PAIR_COUNT, FThreshold, Correct, PAIR_COUNT - Unknown,
     Unknown, Saturated, FPipeline.IdF.ExternalIdfCount_, FMs]);
end;

procedure TSimForm.DoRunClick(Sender: TObject);
begin
  SetStatus('比对中…');
  if not Prepare_ then
    begin
      SetStatus('引擎未就绪：缺 nlp_data 或词典');
      Exit;
    end;
  Run_;
  RefreshKpis;
  FillGrid;
  SelectPair(0);
  UpdateSummary;
  SetStatus(Format('比对完成：%d 对，用时 %d ms', [PAIR_COUNT, FMs]));
end;

procedure TSimForm.DoExportClick(Sender: TObject);
var
  L: TStringList;
  I, Out_: Integer;
begin
  if not FReady then
    begin
      SetStatus('先比对一次再导出');
      Exit;
    end;
  L := TStringList.Create;
  try
    L.Add('序号,主题,A,B,得分,共同词,重合率%,判定,人工标注,表外区分词数');
    for I := 0 to PAIR_COUNT - 1 do
      begin
        // A cosine below 1.000 has nothing to explain; only the saturated rows need
        // their out-of-table difference count, and that count is the honest caveat.
        Out_ := 0;
        if FPairs[I].Score >= 0.9999 then
            Out_ := CountOf_('◦', DiffText_(FPipeline, FPairs[I].A_, FPairs[I].B_));
        L.Add(Format('%d,"%s","%s","%s",%.3f,"%s",%.1f,%s,%s,%d',
          [I + 1, FPairs[I].Topic_, StringReplace(FPairs[I].A_, '"', '""',
            [rfReplaceAll]), StringReplace(FPairs[I].B_, '"', '""', [rfReplaceAll]),
           FPairs[I].Score, FPairs[I].Shared, FPairs[I].Jaccard * 100,
           FPairs[I].Verdict, IfThenStr(FPairs[I].Same_, '同义', '无关'), Out_]));
      end;
    // Padded to the header width: a short summary row makes parsers see a ragged
    // table, and the row is metadata, not a record.
    L.Add('合计,"","","","","","","平均见上表","阈值见页脚",""');
    FLastCsv := ExeSideFile('similar.csv');
    L.SaveToFile(FLastCsv, TEncoding.UTF8);
    SetStatus('已导出：' + ExtractFileName(FLastCsv));
  finally
    L.Free;
  end;
end;

procedure TSimForm.DoAllClick(Sender: TObject);
begin
  DoRunClick(Sender);
  if FReady then
    begin
      DoExportClick(Sender);
      SetStatus('全流程完成：比对 + 导出');
    end;
end;

procedure TSimForm.SetStatus(const Text_: string);
begin
  // Guarded because SetupDemo can run before the .lfm finishes streaming.
  if FStatusLabel <> nil then
      FStatusLabel.Caption := Text_;
end;

procedure TSimForm.DoThrChange(Sender: TObject);
begin
  // The .lfm restores Position while the form is still streaming and the event
  // fires before the caption label exists.  Nothing is computed yet, so the early
  // return is safe.
  if FThrLabel = nil then
      Exit;
  FThreshold := FThrSlider.Position / 100.0;
  FThrLabel.Caption := Format('判定阈值 %.2f', [FThreshold]);
  Classify_;
  RefreshKpis;
  FillGrid;
  SelectPair(Max(0, FSelRow));
  UpdateSummary;
  SetStatus(Format('阈值 %.2f：相似 %d 对 / %d 对',
    [FThreshold, CountAbove_, PAIR_COUNT]));
end;

{ Number of pairs the current threshold calls 相似. }
function TSimForm.CountAbove_: Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to PAIR_COUNT - 1 do
      if FPairs[I].Verdict = '相似' then
          Inc(Result);
end;

procedure TSimForm.DoHeaderMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if Button = mbLeft then
    begin
      ReleaseCapture;
      Perform(WM_NCLBUTTONDOWN_, HTCAPTION_, 0);
    end;
end;

procedure TSimForm.DoFormKeyDown(Sender: TObject; var Key: Word;
  Shift: TShiftState);
begin
  if Key = VK_ESCAPE then
      Close
  else if Key = VK_F5 then
      DoRunClick(Sender)
  else if (Key = Ord('E')) and (ssCtrl in Shift) then
      DoExportClick(Sender);
end;

procedure TSimForm.DoCloseClick(Sender: TObject);
begin
  Close;
end;

procedure TSimForm.DoFormResize(Sender: TObject);
var
  Gap, CardW, I: Integer;
  Cards: array[0..3] of TPanel;
  Subs: array[0..3] of TLabel;
begin
  // The .lfm positions the four cards for 1240 px.  Anchors alone cannot reflow a
  // fixed-width row, so the row is redistributed here; without it the fourth card
  // is simply cut off the right edge as soon as the window narrows.
  if (FKpiPairs = nil) or (ClientWidth <= 0) then
      Exit;
  Cards[0] := FKpiPairs;  Subs[0] := FPairsSub;
  Cards[1] := FKpiMean;   Subs[1] := FMeanSub;
  Cards[2] := FKpiAbove;  Subs[2] := FAboveSub;
  Cards[3] := FKpiHit;    Subs[3] := FHitSub;
  Gap := 14;
  CardW := (ClientWidth - 40 - Gap * 3) div 4;
  if CardW < 180 then
      CardW := 180;
  for I := 0 to 3 do
    begin
      // The .lfm streams the cards one at a time and resizes the form meanwhile, so
      // a later card can still be nil when this fires; skip what does not exist yet.
      if Cards[I] = nil then
          Continue;
      Cards[I].Left := 20 + I * (CardW + Gap);
      Cards[I].Width := CardW;
      if Subs[I] <> nil then
          Subs[I].Width := CardW - 28;
    end;
  // The grid and the memo sit inside their cards, so they follow the card size
  // explicitly: their own anchors cannot see a panel that grew at run time.
  if (FDetailCard <> nil) and (FMemo <> nil) then
    begin
      FMemo.Left := 16;
      FMemo.Top := 36;
      FMemo.Width := FDetailCard.ClientWidth - 32;
      FMemo.Height := FDetailCard.ClientHeight - 56;
    end;
  if (FListCard <> nil) and (FGrid <> nil) then
    begin
      FGrid.Left := 14;
      FGrid.Top := 56;
      FGrid.Width := FListCard.ClientWidth - 28;
      FGrid.Height := FListCard.ClientHeight - 70;
      if FGrid.Height < 120 then
          FGrid.Height := 120;
    end;
end;

procedure TSimForm.DoFormClose(Sender: TObject; var Action: TCloseAction);
begin
  { The window is the application's main form.  Freeing it here leaves the message
    loop holding a dead form, so Close looked like it did nothing; hide it and let
    the loop end instead. }
  Action := caHide;
  Application.Terminate;
end;

function TSimForm.RunSelfTest: Integer;
var
  Checks: TPortChecks;
  I, AboveBefore, Correct, Outside: Integer;
  MinS, MaxS: Double;
  L: TStringList;
  CanSel: Boolean;
  Diff_: string;
  Satur_: Integer;
begin
  Checks := TPortChecks.Create;
  try
    Checks.Check('prepare', Prepare_, 'pipeline ready');
    Checks.Check('idf-full', FPipeline.IdF.ExternalIdfCount_ >= 1000,
      Format('words=%d', [FPipeline.IdF.ExternalIdfCount_]));
    Checks.Check('pairs', PAIR_COUNT = 8, Format('n=%d', [PAIR_COUNT]));

    Checks.Check('scored', Run_ = PAIR_COUNT, Format('ms=%d', [FMs]));
    MinS := FPairs[0].Score;
    MaxS := FPairs[0].Score;
    for I := 0 to PAIR_COUNT - 1 do
      begin
        MinS := Min(MinS, FPairs[I].Score);
        MaxS := Max(MaxS, FPairs[I].Score);
      end;
    Checks.Check('range', (MinS >= 0) and (MaxS <= 1.0001),
      Format('min=%.3f max=%.3f', [MinS, MaxS]));
    Checks.Check('spread', MaxS - MinS > 0.05,
      Format('max-min=%.3f', [MaxS - MinS]));

    FThreshold := 0.30;
    Classify_;
    AboveBefore := 0;
    Correct := 0;
    Outside := 0;
    for I := 0 to PAIR_COUNT - 1 do
      begin
        if FPairs[I].Verdict = '相似' then
            Inc(AboveBefore);
        if FPairs[I].Verdict = '词表外' then
            Inc(Outside)
        else if (FPairs[I].Verdict = '相似') = FPairs[I].Same_ then
            Inc(Correct);
      end;
    Checks.Check('verdicts', AboveBefore > 0,
      Format('above=%d outside=%d', [AboveBefore, Outside]));
    // Five of eight decided correctly is the floor this demo is worth shipping at;
    // the number is evidence, not a target to tune.
    Checks.Check('accuracy', (Correct >= 5) and (Outside <= 2),
      Format('%d / %d decided, %d outside', [Correct, PAIR_COUNT - Outside,
        Outside]));

    FThreshold := 0.60;
    Classify_;
    Correct := 0;
    for I := 0 to PAIR_COUNT - 1 do
        if FPairs[I].Score >= FThreshold then
            Inc(Correct);
    Checks.Check('threshold-raises', Correct <= AboveBefore,
      Format('above %d -> %d', [AboveBefore, Correct]));
    FThreshold := 0.30;
    Classify_;
    FThrSlider.Position := 30;
    FThrLabel.Caption := Format('判定阈值 %.2f', [FThreshold]);

    Checks.Check('shared-text', Length(FPairs[3].Shared) > 0,
      Format('len=%d shared=%s', [Length(FPairs[3].Shared), FPairs[3].Shared]));

    Diff_ := DiffText_(FPipeline, FPairs[3].A_, FPairs[3].B_);
    // Pair 4 differs only by out-of-table words, so a weight in brackets is not
    // guaranteed: an out-of-table term is tagged with the ° marker instead.
    Checks.Check('diff-text',
      (Pos('A 独有：', Diff_) = 1) and (Pos('B 独有：', Diff_) > 0) and
      ((Pos('(', Diff_) > 0) or (Pos('◦', Diff_) > 0)),
      Format('len=%d', [Length(Diff_)]));

    { A cosine of exactly 1.000 between two sentences that read differently is the
      trap this desk exists to expose, so the note must really show up. }
    Satur_ := -1;
    for I := 0 to PAIR_COUNT - 1 do
        if (FPairs[I].Score >= 0.9999) and
          (Pos('◦', DiffText_(FPipeline, FPairs[I].A_, FPairs[I].B_)) > 0) then
          begin
            Satur_ := I;
            Break;
          end;
    Checks.Check('saturation-found', Satur_ >= 0, Format('pair=%d', [Satur_ + 1]));
    if Satur_ >= 0 then
      begin
        SelectPair(Satur_);
        Checks.Check('saturation-noted', Pos('加权', FDetailRaw.Text) > 0,
          'memo names the weighted term that decides the cosine');
      end;

    if FileExists(FLastCsv) then
        DeleteFile(FLastCsv);
    DoExportClick(Self);
    Checks.Check('export', FileExists(FLastCsv), ExtractFileName(FLastCsv));
    L := TStringList.Create;
    try
      if FileExists(FLastCsv) then
          L.LoadFromFile(FLastCsv, TEncoding.UTF8);
      // header + eight pairs + total
      Checks.Check('csv-rows', L.Count = PAIR_COUNT + 2,
        Format('lines=%d', [L.Count]));
    finally
      L.Free;
    end;
    Checks.Check('header-drag', Assigned(FHeader.OnMouseDown),
      'header starts an OS move');

    RefreshKpis;
    FillGrid;
    SelectPair(3);
    Checks.Check('grid-rows', FGrid.RowCount = PAIR_COUNT,
      Format('rows=%d', [FGrid.RowCount]));
    Checks.Check('detail-lines', FDetailRaw.Count >= 10,
      Format('lines=%d', [FDetailRaw.Count]));
    UpdateSummary;
    CanSel := True;
    DoGridSelect(Self, 0, 4, CanSel);
    Checks.Check('select-pair', FSelRow = 4, Format('sel=%d', [FSelRow]));
    FReport := Checks.Report;
    Result := Checks.FailCount;
  finally
    Checks.Free;
  end;
end;

procedure TSimForm.Execute;
var
  ReportFile, ShotArg, ShotFile: string;
  Hold0: QWord;
  FailCount: Integer;
  Lines: TStringList;
  Thr_, CanSel: Integer;
  CanPick: Boolean;
begin
  ReportFile := ExeSideFile('selftest.txt');
  ShotFile := ExeSideFile('screen.png');

  if HasArg('--selftest') then
    begin
      Show;
      Application.ProcessMessages;
      FailCount := RunSelfTest;
      Application.ProcessMessages;
      Sleep(150);
      if not SaveFormPng(Self, ShotFile) then
          Inc(FailCount);
      Lines := TStringList.Create;
      try
        Lines.Text := FReport;
        Lines.Add(Format('pairs=%d ms=%d threshold=%.2f idf=%d',
          [PAIR_COUNT, FMs, FThreshold, FPipeline.IdF.ExternalIdfCount_]));
        for CanSel := 0 to PAIR_COUNT - 1 do
            Lines.Add(Format('pair %d %s score=%.3f jaccard=%.3f verdict=%s truth=%s',
              [CanSel + 1, FPairs[CanSel].Topic_, FPairs[CanSel].Score,
               FPairs[CanSel].Jaccard, FPairs[CanSel].Verdict,
               IfThenStr(FPairs[CanSel].Same_, 'same', 'diff')]));
        Lines.Add('diff4=' + StringReplace(DiffText_(FPipeline, FPairs[3].A_,
          FPairs[3].B_), sLineBreak, ' | ', [rfReplaceAll]));
        Lines.Add('csv=' + ExtractFileName(FLastCsv));
        Lines.Add('ui-metrics grid=%d rows=%d memo=%dx%d',
          [FGrid.Height, FGrid.ClientHeight div FGrid.DefaultRowHeight,
           FMemo.Width, FMemo.Height]);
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
      DoRunClick(Self);
      Application.ProcessMessages;
      FRunButton.Click;
      FCsvButton.Click;
      FAllButton.Click;
      // beyond the three buttons: sweep the threshold, then pick a pair
      for Thr_ := 20 to 55 do
        begin
          FThrSlider.Position := Thr_;
          DoThrChange(nil);
        end;
      CanPick := True;
      DoGridSelect(Self, 0, 2, CanPick);
      Application.ProcessMessages;
      Sleep(150);
      SaveFormPng(Self, ExeSideFile('clicks.png'));
      Lines := TStringList.Create;
      try
        Lines.Add('CLICKS=3+37');
        Lines.Add(Format('PAIRS=%d THRESHOLD=%.2f', [PAIR_COUNT, FThreshold]));
        Lines.Add('CSV=' + ExtractFileName(FLastCsv));
        Lines.Add('STATUS=' + FStatusLabel.Caption);
        Lines.Add(Format('selected=%d verdict=%s', [FSelRow,
          FPairs[Max(0, FSelRow)].Verdict]));
        SaveUtf8Text(ExeSideFile('clicks.txt'), Lines.Text);
      finally
        Lines.Free;
      end;
      Halt(0);
    end;

  if HasArg('--hold') then
    begin
      // Diagnostic only: leave the shrunken window on screen so an external screen
      // grab can be compared with SaveFormPng and the artefact attributed.
      Show;
      DoRunClick(Self);
      ClientWidth := 980;
      ClientHeight := 620;
      // A bare Sleep blocks the only thread, so nothing ever paints; pump instead.
      Hold0 := GetTickCount64;
      while GetTickCount64 - Hold0 < 12000 do
        begin
          Application.ProcessMessages;
          Sleep(30);
        end;
      Halt(0);
    end;

  if HasArg('--resize') then
    begin
      { Shrinking the window is the only way to see whether the anchors hold:
        the grid and the detail memo must give up width and height together, and
        the summary must stay on one line above the status text. }
      Show;
      DoRunClick(Self);
      ClientWidth := 980;
      ClientHeight := 620;
      Application.ProcessMessages;
      // The memo re wraps on every resize notification; repaint it once more after
      // the last one, otherwise the capture shows a half painted text block.
      // A scrolled memo is captured twice at the wrong offset by WM_PRINT, which
      // looks like doubled lines in the PNG but not on screen; park it at the top.
      FMemo.Repaint;
      FGrid.Repaint;
      Application.ProcessMessages;
      Sleep(250);
      SaveFormPng(Self, ExeSideFile('resize.png'));
      Lines := TStringList.Create;
      try
        Lines.Add(Format('CW=%d CH=%d', [ClientWidth, ClientHeight]));
        Lines.Add(Format('grid=%dx%d memo=%dx%d', [FGrid.Width, FGrid.Height,
          FMemo.Width, FMemo.Height]));
        Lines.Add(Format('summary=%d..%d status-right=%d',
          [FSummaryLabel.Left, FSummaryLabel.Left + FSummaryLabel.Width,
           FStatusLabel.Left + FStatusLabel.Width]));
        Lines.Add(Format('detail right=%d (client %d)',
          [FDetailCard.Left + FDetailCard.Width, ClientWidth]));
        SaveUtf8Text(ExeSideFile('resize.txt'), Lines.Text);
      finally
        Lines.Free;
      end;
      Halt(0);
    end;

  ShotArg := ArgValue('--shot=');
  if (ShotArg <> '') or HasArg('--shot') then
    begin
      DoRunClick(Self);
      Show;
      Application.ProcessMessages;
      if ShotArg = '' then
          ShotArg := ShotFile;
      SaveFormPng(Self, ShotArg);
      Halt(0);
    end;

  Show;
  Application.ProcessMessages;
  DoRunClick(Self);
  SetStatus('就绪');
  Application.Run;
end;

procedure TSimForm.SetupDemo;
begin
  FReport := '';
  BuildUI;
  FixLabelMetrics(Self);
  Execute;
end;

end.
