unit _522_TermForm;

{
  Demo 522 - terminology consistency desk.

  Delphi original: S:\NLP_Demo\_522_NLP_TermDesk\_522_TermForm.pas.

  One product note written by three teams over two weeks.  The same object is
  called iPhone 15, iPhone15, iphone 15 and 苹果手机 15 somewhere in it.  The desk
  collects the surface forms listed in a hand agreed glossary, groups them, and
  reports how many spots a copy editor has to touch to leave one spelling per term.

  The glossary is data, not magic: it is the pair list printed in the desk.  Every
  form the note uses is listed in it, so no guessing is involved.
}

{$MODE DELPHI}{$H+}{$codepage utf8}

interface

uses
  SysUtils, Classes, Math, Graphics, Controls, Forms, StdCtrls, ExtCtrls, Grids,
  Types, LCLType, LCLIntf,
  Z.Core, Z.PascalStrings, Z.UPascalStrings, Z.ListEngine,
  Z.NLP.Env, Z.NLP.Pipeline,
  NLPDemo.Kit;

const
  WM_NCLBUTTONDOWN_ = $00A1;
  HTCAPTION_ = 2;

  GROUP_MAX = 24;
  MIN_COUNT = 2;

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
  TTermGroup = record
    Key: string;
    Suggest: string;
    Total: Integer;
    Replaceable: Integer;
    Variants: Integer;
    Detail: string;
    Near: Boolean;
  end;

  TTermForm = class(TForm)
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

    FKpiTerms: TPanel;
    FTermsCap: TLabel;
    FTermsVal: TLabel;
    FTermsSub: TLabel;
    FKpiGroups: TPanel;
    FGroupsCap: TLabel;
    FGroupsVal: TLabel;
    FGroupsSub: TLabel;
    FKpiSpots: TPanel;
    FSpotsCap: TLabel;
    FSpotsVal: TLabel;
    FSpotsSub: TLabel;
    FKpiNear: TPanel;
    FNearCap: TLabel;
    FNearVal: TLabel;
    FNearSub: TLabel;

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
    FReady: Boolean;
    FGroups: array[0..GROUP_MAX - 1] of TTermGroup;
    FCount: Integer;
    FGate: Integer;
    FSelRow: Integer;
    FReport: string;
    FMs: Integer;
    FLastCsv: string;
    FSubFull: string;
    FStatusFull: string;

    function Prepare_: Boolean;
    function CountOf_(const S: string): Integer;
    function Scan_: Integer;
    procedure SetStatus(const Text_: string);
    procedure BuildUI;
    procedure RefreshKpis;
    procedure FillGrid;
    procedure UpdateSummary;
    function SpotCount_: Integer;
    function NearCount_: Integer;
    function VariantCount_: Integer;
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
  TermForm: TTermForm;

implementation

{$R *.lfm}

{ The note.  Every variant below is deliberate; this is the document a copy
  editor is asked to normalise. }
const
  NOTE: array[0..5] of string = (
    '本季度产品说明由市场、售后和技术三个小组共同整理，术语和写法还没有统一，' +
    '以下是初稿，请以最终修订版为准。',
    '主机方面，iPhone15 新增了卫星消息，iphone 15 的续航比上一代多出两小时，' +
    '苹果手机 15 的相机在夜景模式下噪点更少，三处说法指的是同一台机器。',
    '充电配件方面，随机附送充电宝一只，容量五千毫安时，支持双向快充；' +
    '移动电源的说明书另外单独印刷，请勿混用两种叫法对外宣传。',
    '接口统一为 type-c，旧款配件是 USB-C 转接头，typec 线材需要单独采购，' +
    '包装清单里写的 Type-C 与正文一致。',
    '无线连接支持 Wi-Fi 6，wi-fi 5 的老路由器也能兼容，wifi 图标在状态栏右侧，' +
    '开启热点时会提示一次流量消耗。',
    '售后入口在微信小程序里，WeChat 搜索“服务大厅”即可，客服提醒不要在威信群里' +
    '提交订单号，也不要在 wechat 朋友圈发布维修单截图。');

  { Glossary pairs: canonical<TAB>variant<TAB>variant...  Only pairs a human has
    already agreed on live here. }
  GLOSSARY: array[0..4] of string = (
    'iPhone 15'#9'iPhone15'#9'iphone 15'#9'iphone15'#9'苹果手机 15',
    '微信'#9'WeChat'#9'wechat'#9'威信',
    '充电宝'#9'移动电源',
    'Type-C'#9'type-c'#9'USB-C'#9'typec',
    'Wi-Fi'#9'wi-fi'#9'wifi');

function CountCommas_(const S: string): Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 1 to Length(S) do
      if S[I] = ',' then
          Inc(Result);
end;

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

{ Fit_ cuts on character boundaries: a byte cut lands inside a UTF-8 character
  and paints a replacement glyph. }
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

function NoteText_: string;
var
  I: Integer;
begin
  Result := '';
  for I := 0 to High(NOTE) do
      Result := Result + NOTE[I];
end;

constructor TTermForm.Create(AOwner: TComponent);
begin
  { Pipeline exists before streaming: the grid handlers the .lfm fires while
    loading must never meet a nil field. }
  inherited Create(AOwner);
  FPipeline := TNLP_Pipeline.Create;
  FCount := 0;
  FGate := MIN_COUNT;
  FSelRow := 0;
  FReport := '';
  FReady := False;
  Caption := 'NLP 522 术语一致台';
  Application.Title := Caption;
end;

destructor TTermForm.Destroy;
begin
  DisposeObject(FPipeline);
  inherited Destroy;
end;

function TTermForm.Prepare_: Boolean;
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

{ Plain substring count over the whole note.  Exact for this document: no form is
  a prefix of another one that also matters here. }
function TTermForm.CountOf_(const S: string): Integer;
var
  Whole: string;
  P, Start: Integer;
begin
  Result := 0;
  if S = '' then
      Exit;
  Whole := NoteText_;
  Start := 1;
  P := Pos(S, Whole);
  while P > 0 do
    begin
      Inc(Result);
      { Absolute index right after this hit; re-search only the remainder so the
        same bytes are never counted twice. }
      Start := Start + P + Length(S) - 1;
      if Start > Length(Whole) then
          Break;
      P := Pos(S, Copy(Whole, Start, MaxInt));
    end;
end;

{ One pass over the glossary.  Each line is self contained, so no de-duplication
  table is needed and the group order stays the order a human wrote it in.
  The agreed spelling is a surface too: it must win the election when it is also
  the most used form, otherwise a rare variant would be suggested. }
function TTermForm.Scan_: Integer;
var
  Fields: TStringList;
  I, J, Total, Variants, BestCnt: Integer;
  Canon, S, Detail, Best: string;
  T64s: QWord;

  procedure Take_(const Surface_: string);
  var
    N: Integer;
  begin
    N := CountOf_(Surface_);
    if N <= 0 then
        Exit;
    Inc(Total, N);
    Inc(Variants);
    if N > BestCnt then
      begin
        BestCnt := N;
        Best := Surface_;
      end;
    if Detail <> '' then
        Detail := Detail + ' · ';
    Detail := Detail + Surface_ + '×' + IntToStr(N);
  end;

begin
  Result := 0;
  FCount := 0;
  FMs := 0;
  T64s := GetTickCount64;
  Fields := TStringList.Create;
  try
    for I := 0 to High(GLOSSARY) do
      begin
        if FCount >= GROUP_MAX then
            Break;
        Fields.Clear;
        Fields.Delimiter := #9;
        Fields.StrictDelimiter := True;
        Fields.DelimitedText := GLOSSARY[I];
        if Fields.Count < 2 then
            Continue;
        Canon := Fields[0];
        Total := 0;
        Variants := 0;
        Best := '';
        BestCnt := 0;
        Detail := '';
        Take_(Canon);
        for J := 1 to Fields.Count - 1 do
            Take_(Fields[J]);
        if Total < FGate then
            Continue;
        if Best = '' then
            Best := Canon;
        FGroups[FCount].Key := Canon;
        FGroups[FCount].Suggest := Best;
        FGroups[FCount].Total := Total;
        FGroups[FCount].Variants := Variants;
        FGroups[FCount].Replaceable := Total - BestCnt;
        FGroups[FCount].Detail := Detail;
        FGroups[FCount].Near := Variants > 1;
        Inc(FCount);
      end;
    Result := FCount;
    FMs := Integer(GetTickCount64 - T64s);
  finally
    Fields.Free;
  end;
end;

function TTermForm.VariantCount_: Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to FCount - 1 do
      Inc(Result, FGroups[I].Variants);
end;

function TTermForm.SpotCount_: Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to FCount - 1 do
      Inc(Result, FGroups[I].Replaceable);
end;

function TTermForm.NearCount_: Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to FCount - 1 do
      if FGroups[I].Variants > 1 then
          Inc(Result);
end;

procedure TTermForm.BuildUI;
begin
  // Data only: geometry, captions and event links come from the .lfm.
  FSubFull := FSubTitle.Caption;
  FSubTitle.AutoSize := False;
  FSubTitle.WordWrap := False;
  FStatusLabel.AutoSize := False;
  FStatusLabel.WordWrap := False;

  SetCard_(FTermsCap, FTermsVal, FTermsSub, '候选写法', '—', '出现的不同写法', C_ACCENT);
  SetCard_(FGroupsCap, FGroupsVal, FGroupsSub, '术语组', '—', '同一件事的写法归到一起', C_GREEN);
  SetCard_(FSpotsCap, FSpotsVal, FSpotsSub, '需替换', '—', '统一后要改的地方数', C_AMBER);
  SetCard_(FNearCap, FNearVal, FNearSub, '多写法组', '—', '一组里不止一种写法', C_RED);

  { ssBoth would paint both bars even when nothing overflows and steal 17px. }
  FGrid.ScrollBars := ssAutoBoth;
  FGrid.ColWidths[0] := 46;
  FGrid.ColWidths[1] := 300;
  FGrid.ColWidths[2] := 170;
  FGrid.ColWidths[3] := 120;
  FGrid.ColWidths[4] := 536;
  FGrid.RowCount := 1;
  FGrid.Cells[1, 0] := '（尚未检查）';

  if FSlider <> nil then
    begin
      FSlider.Min := 1;
      FSlider.Max := 6;
      FSlider.Position := MIN_COUNT;
    end;
  if FGateLabel <> nil then
      FGateLabel.Caption := Format('最少出现 %d 次', [FGate]);

  RefreshKpis;
  UpdateSummary;
end;

procedure TTermForm.SetStatus(const Text_: string);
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

procedure TTermForm.DoHeadPaint(Sender: TObject);
const
  HEAD: array[0..4] of string = ('#', '术语组', '建议写法', '需替换', '出现的写法');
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
  Th := PB.Canvas.TextHeight('术');
  for I := 0 to 4 do
    begin
      if FGrid <> nil then
        begin
          L := FGrid.CellRect(I, 0).Left;
          if I = 4 then
              R := PB.Width
          else
              R := FGrid.CellRect(I + 1, 0).Left;
        end
      else
        begin
          L := 0;
          R := PB.Width;
        end;
      { The 需替换 column is painted right aligned, so its caption must be too. }
      if I = 3 then
          PB.Canvas.TextRect(Rect(L, 0, R - 6, PB.Height),
            R - 6 - PB.Canvas.TextWidth(HEAD[I]), (PB.Height - Th) div 2, HEAD[I])
      else
          PB.Canvas.TextRect(Rect(L + 6, 0, R, PB.Height), L + 6,
            (PB.Height - Th) div 2, HEAD[I]);
    end;
  PB.Canvas.Pen.Color := C_LINE;
  PB.Canvas.MoveTo(0, PB.Height - 1);
  PB.Canvas.LineTo(PB.Width, PB.Height - 1);
end;

procedure TTermForm.DoGridDraw(Sender: TObject; ACol, ARow: Integer;
  Rect: TRect; State: TGridDrawState);
var
  G: TStringGrid;
  P: TTermGroup;
  S: string;
  Th: Integer;
begin
  if not (Sender is TStringGrid) then
      Exit;
  G := Sender as TStringGrid;
  if (ARow < 0) or (ARow >= FCount) then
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
  Th := G.Canvas.TextHeight('术');

  case ACol of
    0:
      begin
        G.Canvas.Font.Color := C_MUTED;
        S := IntToStr(ARow + 1);
      end;
    1:
      begin
        G.Canvas.Font.Color := C_INK;
        S := P.Key;
      end;
    2:
      begin
        G.Canvas.Font.Color := C_ACCENT;
        S := P.Suggest;
      end;
    3:
      begin
        if P.Replaceable > 0 then
            G.Canvas.Font.Color := C_AMBER
        else
            G.Canvas.Font.Color := C_GREEN;
        S := IntToStr(P.Replaceable);
      end;
    4:
      begin
        if P.Variants > 1 then
            G.Canvas.Font.Color := C_SLATE
        else
            G.Canvas.Font.Color := C_MUTED;
        S := P.Detail;
      end;
  else
    S := '';
  end;

  G.Canvas.Brush.Style := bsClear;
  if ACol = 3 then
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

procedure TTermForm.DoGridSelect(Sender: TObject; Col, Row: Integer;
  var CanSelect: Boolean);
begin
  CanSelect := True;
  { The .lfm fires this while streaming RowCount, before any scan. }
  if not FReady then
      Exit;
  if (Row < 0) or (Row >= FCount) then
      Exit;
  FSelRow := Row;
  SetStatus(Format('第 %d 组 · %s → 建议 %s · %d 处待改 · %s',
    [Row + 1, FGroups[Row].Key, FGroups[Row].Suggest,
     FGroups[Row].Replaceable, FGroups[Row].Detail]));
  FGrid.Invalidate;
end;

procedure TTermForm.DoSliderChange(Sender: TObject);
begin
  if FSlider = nil then
      Exit;
  FGate := FSlider.Position;
  if FGateLabel <> nil then
      FGateLabel.Caption := Format('最少出现 %d 次', [FGate]);
  if FCount = 0 then
      Exit;
  Scan_;
  RefreshKpis;
  FillGrid;
  UpdateSummary;
  SetStatus(Format('门限 %d 次：%d 组', [FGate, FCount]));
end;

procedure TTermForm.RefreshKpis;
begin
  SetCard_(FTermsCap, FTermsVal, FTermsSub, '候选写法',
    IntToStr(VariantCount_), '出现的不同写法', C_ACCENT);
  SetCard_(FGroupsCap, FGroupsVal, FGroupsSub, '术语组', IntToStr(FCount),
    '同一件事的写法归到一起', C_GREEN);
  SetCard_(FSpotsCap, FSpotsVal, FSpotsSub, '需替换', IntToStr(SpotCount_),
    '统一后要改的地方数', C_AMBER);
  SetCard_(FNearCap, FNearVal, FNearSub, '多写法组', IntToStr(NearCount_),
    '一组里不止一种写法', C_RED);
end;

procedure TTermForm.FillGrid;
var
  I: Integer;
begin
  FGrid.RowCount := Max(1, FCount);
  for I := 0 to FCount - 1 do
    begin
      FGrid.Cells[0, I] := IntToStr(I + 1);
      FGrid.Cells[1, I] := FGroups[I].Key;
      FGrid.Cells[2, I] := FGroups[I].Suggest;
      FGrid.Cells[3, I] := IntToStr(FGroups[I].Replaceable);
      FGrid.Cells[4, I] := FGroups[I].Detail;
    end;
  FGrid.Invalidate;
end;

procedure TTermForm.UpdateSummary;
begin
  if FSummaryLabel = nil then
      Exit;
  if FCount = 0 then
    begin
      FSummaryLabel.Caption := '没有达到门限的写法';
      Exit;
    end;
  FSummaryLabel.Caption := Format(
    '术语组 %d · 待改 %d 处 · 门限 %d 次 · 篇幅 %d 字 · 用时 %d ms',
    [FCount, SpotCount_, FGate, Chars_(NoteText_), FMs]);
end;

procedure TTermForm.DoRunClick(Sender: TObject);
begin
  SetStatus('按别名表与归一规则扫一遍…');
  Scan_;
  RefreshKpis;
  FillGrid;
  UpdateSummary;
  SetStatus(Format('检查完成：%d 组，用时 %d ms', [FCount, FMs]));
end;

procedure TTermForm.DoExportClick(Sender: TObject);
var
  L: TStringList;
  I: Integer;
begin
  if FCount = 0 then
    begin
      SetStatus('先查一遍再导出');
      Exit;
    end;
  L := TStringList.Create;
  try
    L.Add('序号,术语组,建议写法,出现次数,需替换,写法明细');
    for I := 0 to FCount - 1 do
        L.Add(Format('%d,"%s","%s",%d,%d,"%s"',
          [I + 1, FGroups[I].Key, FGroups[I].Suggest, FGroups[I].Total,
           FGroups[I].Replaceable, FGroups[I].Detail]));
    L.Add(Format('合计,"门限 %d 次","篇幅 %d 字","","",""',
      [FGate, Chars_(NoteText_)]));
    FLastCsv := ExeSideFile('terms.csv');
    SaveUtf8Text(FLastCsv, L.Text);
    SetStatus('已导出：' + ExtractFileName(FLastCsv));
  finally
    L.Free;
  end;
end;

procedure TTermForm.DoAllClick(Sender: TObject);
begin
  DoRunClick(nil);
  DoExportClick(nil);
  SetStatus('全流程完成：检查 + 导出');
end;

procedure TTermForm.DoHeaderMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if Button = mbLeft then
    begin
      ReleaseCapture;
      Perform(WM_NCLBUTTONDOWN_, HTCAPTION_, 0);
    end;
end;

procedure TTermForm.DoFormKeyDown(Sender: TObject; var Key: Word;
  Shift: TShiftState);
begin
  if Key = VK_ESCAPE then
      Close
  else if Key = VK_F5 then
      DoRunClick(Sender)
  else if (Key = Ord('E')) and (ssCtrl in Shift) then
      DoExportClick(Sender);
end;

procedure TTermForm.DoCloseClick(Sender: TObject);
begin
  Close;
end;

procedure TTermForm.DoFormClose(Sender: TObject; var Action: TCloseAction);
begin
  { Main form: freeing it here leaves the message loop with a dead form. }
  Action := caHide;
  Application.Terminate;
end;

procedure TTermForm.DoFormResize(Sender: TObject);
var
  Gap, CardW, I, Rest, KeyW, DetailW: Integer;
  Cards: array[0..3] of TPanel;
begin
  if (FKpiTerms = nil) or (ClientWidth <= 0) then
      Exit;
  Cards[0] := FKpiTerms;
  Cards[1] := FKpiGroups;
  Cards[2] := FKpiSpots;
  Cards[3] := FKpiNear;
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
      { 序号 / 建议写法 / 需替换 are fixed; the two text columns share the rest
        36:64, the ratio of the reference layout (300 : 536). }
      FGrid.ColWidths[0] := 46;
      FGrid.ColWidths[2] := 170;
      FGrid.ColWidths[3] := 120;
      Rest := FGrid.ClientWidth - 6 - 46 - 170 - 120;
      if Rest < 300 then
          Rest := 300;
      KeyW := Round(Rest * 0.36);
      DetailW := Rest - KeyW;
      FGrid.ColWidths[1] := KeyW;
      FGrid.ColWidths[4] := DetailW;
      if FHead <> nil then
        begin
          FHead.Width := FGrid.Width;
          FHead.Invalidate;
        end;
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

function TTermForm.RunSelfTest: Integer;
var
  Checks: TPortChecks;
  I: Integer;
  L: TStringList;
  Joined: string;
  SpotsBefore: Integer;
begin
  Checks := TPortChecks.Create;
  try
    Checks.Check('prepare', Prepare_, 'pipeline and data root');
    Scan_;
    Checks.Check('groups', FCount >= 4, Format('n=%d', [FCount]));

    Joined := '';
    for I := 0 to FCount - 1 do
        Joined := Joined + FGroups[I].Key + '|' + FGroups[I].Detail + ';';
    Checks.Check('ascii-fold', Pos('iPhone15×', Joined) > 0,
      'iPhone15 counted as a surface');
    Checks.Check('glossary', Pos('微信', Joined) > 0, '微信 group exists');
    Checks.Check('spots', SpotCount_ >= 3, Format('n=%d', [SpotCount_]));
    Checks.Check('multi', NearCount_ >= 3, Format('n=%d', [NearCount_]));
    Checks.Check('suggest', Pos('iphone 15×', Joined) > 0,
      'lowercase spaced form counted');

    SpotsBefore := SpotCount_;
    { FPC evaluates arguments right to left, so the count is taken before Check. }
    FGate := 6;
    I := Scan_;
    Checks.Check('gate', I = 0, Format('gate=6 n=%d', [I]));
    FGate := MIN_COUNT;
    Scan_;
    Checks.Check('rescan', (FCount >= 4) and (SpotCount_ = SpotsBefore),
      Format('n=%d spots=%d', [FCount, SpotCount_]));

    DoExportClick(nil);
    Checks.Check('export', FileExists(FLastCsv), ExtractFileName(FLastCsv));
    L := TStringList.Create;
    try
      L.LoadFromFile(FLastCsv);
      Checks.Check('csv-rows', L.Count = FCount + 2, Format('lines=%d', [L.Count]));
    finally
      L.Free;
    end;

    RefreshKpis;
    FillGrid;
    Checks.Check('grid-rows', FGrid.RowCount >= 4, Format('rows=%d', [FGrid.RowCount]));
    UpdateSummary;
    Checks.Check('summary', Pos('术语组', FSummaryLabel.Caption) > 0,
      FSummaryLabel.Caption);
    Checks.Check('header-drag', Assigned(FHeader.OnMouseDown),
      'header starts an OS move');
    { The note is 389 characters: the scan is honestly under one tick, so timing is
      reported but not asserted.  Field count is what a CSV consumer depends on. }
    L := TStringList.Create;
    try
      L.LoadFromFile(FLastCsv);
      Checks.Check('csv-fields', CountCommas_(L[0]) = 5,
        Format('header fields=%d', [CountCommas_(L[0]) + 1]));
    finally
      L.Free;
    end;

    FReport := Checks.Report;
    Result := Checks.FailCount;
  finally
    Checks.Free;
  end;
end;

function TTermForm.RunClicks: Integer;
var
  L: TStringList;
begin
  Show;
  Application.ProcessMessages;
  Sleep(200);
  DoRunClick(nil);
  FSelRow := 0;
  FGrid.Invalidate;
  FSlider.Position := 3;
  DoSliderChange(nil);
  FRunButton.Click;
  FCsvButton.Click;
  FAllButton.Click;
  Application.ProcessMessages;

  L := TStringList.Create;
  try
    L.Add('CLICKS=5');
    L.Add(Format('GROUPS=%d SPOTS=%d VARIANTS=%d', [FCount, SpotCount_, VariantCount_]));
    L.Add(Format('SLIDER=%d GATE=%d', [FSlider.Position, FGate]));
    L.Add('CSV=' + ExtractFileName(FLastCsv));
    L.Add('STATUS=' + FStatusLabel.Caption);
    L.Add(Format('GRID w=%d clientw=%d colsum=%d', [FGrid.Width, FGrid.ClientWidth,
      FGrid.ColWidths[0] + FGrid.ColWidths[1] + FGrid.ColWidths[2] +
      FGrid.ColWidths[3] + FGrid.ColWidths[4]]));
    SaveUtf8Text(ExeSideFile('clicks.txt'), L.Text);
  finally
    L.Free;
  end;
  SaveFormPng(Self, ExeSideFile('clicks.png'));
  Result := 0;
end;

function TTermForm.RunResize: Integer;
var
  L: TStringList;
begin
  Scan_;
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
    L.Add(Format('grid=%dx%d colsum=%d', [FGrid.Width, FGrid.Height,
      FGrid.ColWidths[0] + FGrid.ColWidths[1] + FGrid.ColWidths[2] +
      FGrid.ColWidths[3] + FGrid.ColWidths[4]]));
    L.Add(Format('card4 right=%d (client %d)', [FKpiNear.Left + FKpiNear.Width,
      ClientWidth]));
    SaveUtf8Text(ExeSideFile('resize.txt'), L.Text);
  finally
    L.Free;
  end;
  SaveFormPng(Self, ExeSideFile('resize.png'));
  Result := 0;
end;

procedure TTermForm.Execute;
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
        L.Add(Format('groups=%d spots=%d chars=%d ms=%d',
          [FCount, SpotCount_, Chars_(NoteText_), FMs]));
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
      Scan_;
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

  Scan_;
  RefreshKpis;
  FillGrid;
  UpdateSummary;
  SetStatus('就绪：点一行看写法明细');
  Show;
  Application.ProcessMessages;
  Application.Run;
end;

procedure TTermForm.SetupDemo;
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
