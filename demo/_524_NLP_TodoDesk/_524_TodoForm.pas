unit _524_TodoForm;

{
  Demo 524 - action items out of a meeting transcript.

  Delphi original: S:\NLP_Demo\_524_NLP_TodoDesk\_524_TodoForm.pas.

  Fourteen utterances from a weekly sync, typed the way people actually type: half
  sentences, names at the front, deadlines buried mid clause.  The desk pulls three
  fields out of each line - who owns it, by when, what the action is - then flags the
  ones too vague to hand to anyone.

  Rules, not a model: a name list, a deadline word list, and the position of both
  inside the clause.  Every guess is shown next to the raw line so a reader can see
  why it fired.

  Delphi indexed the strings by byte and compared one byte against three byte
  Chinese literals; under FPC every one of those comparisons silently fails.  The
  port therefore works on characters: CharAt_, CharLenAt_ and IsSepChar_ below.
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

  LINE_MAX = 20;
  ITEM_MAX = 20;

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
  TItem = record
    Raw: string;
    Owner: string;
    Due: string;
    Action: string;
    Score: Integer;
    Complete: Boolean;
  end;

  TTodoForm = class(TForm)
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
    FHintLabel: TLabel;

    FKpiLines: TPanel;
    FLinesCap: TLabel;
    FLinesVal: TLabel;
    FLinesSub: TLabel;
    FKpiItems: TPanel;
    FItemsCap: TLabel;
    FItemsVal: TLabel;
    FItemsSub: TLabel;
    FKpiDue: TPanel;
    FDueCap: TLabel;
    FDueVal: TLabel;
    FDueSub: TLabel;
    FKpiReady: TPanel;
    FReadyCap: TLabel;
    FReadyVal: TLabel;
    FReadySub: TLabel;

    FCard: TPanel;
    FCardTitle: TLabel;
    FHead: TPaintBox;
    FGrid: TStringGrid;

    FSummaryLabel: TLabel;
    FStatusLabel: TLabel;

    procedure DoRunClick(Sender: TObject);
    procedure DoExportClick(Sender: TObject);
    procedure DoAllClick(Sender: TObject);
    procedure DoFilterClick(Sender: TObject);
    procedure DoCloseClick(Sender: TObject);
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
    FLines: array[0..LINE_MAX - 1] of string;
    FLineCount: Integer;
    FItems: array[0..ITEM_MAX - 1] of TItem;
    FCount: Integer;
    FOnlyComplete: Boolean;
    FSelRow: Integer;
    FReport: string;
    FMs: Integer;
    FLastCsv: string;
    FSubFull: string;
    FStatusFull: string;

    function Prepare_: Boolean;
    procedure LoadLines;
    function Extract_: Integer;
    function FindOwner_(const Clause, Speaker: string): string;
    function FindDue_(const Clause: string): string;
    function MakeAction_(const Clause, Due: string): string;
    function VisibleCount: Integer;
    function ItemAt_(Row: Integer): Integer;
    function DueCount_: Integer;
    function ReadyCount_: Integer;
    procedure SetStatus(const Text_: string);
    procedure BuildUI;
    procedure RefreshKpis;
    procedure FillGrid;
    procedure UpdateSummary;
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
  TodoForm: TTodoForm;

implementation

{$R *.lfm}

const
  LINES: array[0..13] of string = (
    '张伟：登录接口的超时问题我来看，周四之前给结论',
    '李娜：我负责整理接口文档，下周一交初稿',
    '王强：支付那块日志不够，请运维把三天前的日志捞出来',
    '陈静：测试环境下周才能到位，我先写用例',
    '张伟：监控告警的阈值太低了，我来调，本周五改完',
    '赵磊：客户端崩溃率的事我跟进一下，月底前给数据',
    '李娜：发布流程要补个回滚步骤，我来写，明天给',
    '王强：这个需求范围还没定，先别排期',
    '陈静：性能压测需要一台独立机器，申请单我提',
    '赵磊：灰度名单我来整理，下周三之前发群里',
    '孙敏：文档里的截图过期了，我换一批，今天下班前',
    '张伟：下周评审的时间还没人定',
    '孙敏：第三方支付的对账脚本我核对，周五给结果',
    '陈静：回归用例我来补，三天内完成');

  NAMES: array[0..5] of string =
    ('张伟', '李娜', '王强', '陈静', '赵磊', '孙敏');

  DUE_WORDS: array[0..10] of string = ('周四', '周五', '本周五', '下周一', '下周三',
    '月底', '月底前', '明天', '今天下班前', '三天内', '下周');

{ FPC types an inline Chinese literal as UnicodeString, so Pos() against it returns a
  character index while Copy() still counts bytes - a silent mix.  These typed string
  constants keep everything on UTF-8 AnsiString and byte offsets. }
const
  SEP_COLON: string = '：';
  ME_WORD: string = '我';
  SUMMARY_WORD: string = '待办';
  LEAD_WO_LAI: string = '我来';
  LEAD_WO: string = '我';
  LEAD_LAI: string = '来';
  WORD_FUZE: string = '负责';

  { Deadline particles that stick to the due word: 周四之前 / 月底前 / 三天内. }
  PARTICLES: array[0..4] of string = ('之', '前', '后', '内', '底');

  { Separators a clause may start or end with. }
  SEPS: array[0..5] of string = (' ', '，', '、', '；', '。', '：');

{ Length of the UTF-8 character that starts at P; 1 when P is out of range. }
function CharLenAt_(const S: string; P: Integer): Integer;
var
  B: Byte;
begin
  Result := 1;
  if (P < 1) or (P > Length(S)) then
      Exit;
  B := Ord(S[P]);
  if (B and $80) = 0 then
      Result := 1
  else if (B and $E0) = $C0 then
      Result := 2
  else if (B and $F0) = $E0 then
      Result := 3
  else if (B and $F8) = $F0 then
      Result := 4;
  if P + Result - 1 > Length(S) then
      Result := 1;
end;

function CharAt_(const S: string; P: Integer): string;
begin
  Result := Copy(S, P, CharLenAt_(S, P));
end;

{ Byte offset of the last character, so trailing punctuation can be cut safely. }
function LastCharStart_(const S: string): Integer;
var
  P: Integer;
begin
  Result := 0;
  P := 1;
  while P <= Length(S) do
    begin
      Result := P;
      Inc(P, CharLenAt_(S, P));
    end;
end;

{ The separators a task line starts or ends with: ASCII space and the full width
  comma, enumeration mark, semicolon, full stop and colon. }
function IsSepChar_(const C: string): Boolean;
var
  I: Integer;
begin
  Result := False;
  if C = '' then
      Exit;
  for I := 0 to High(SEPS) do
      if C = SEPS[I] then
          Exit(True);
end;

function IsParticle_(const C: string): Boolean;
var
  I: Integer;
begin
  Result := False;
  for I := 0 to High(PARTICLES) do
      if C = PARTICLES[I] then
          Exit(True);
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

constructor TTodoForm.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  FPipeline := TNLP_Pipeline.Create;
  FLineCount := 0;
  FCount := 0;
  FOnlyComplete := False;
  FSelRow := 0;
  FReport := '';
  FReady := False;
  FMs := 0;
  Caption := 'NLP 524 待办抽取台';
  Application.Title := Caption;
end;

destructor TTodoForm.Destroy;
begin
  DisposeObject(FPipeline);
  inherited Destroy;
end;

function TTodoForm.Prepare_: Boolean;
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

procedure TTodoForm.LoadLines;
var
  I: Integer;
begin
  FLineCount := Length(LINES);
  if FLineCount > LINE_MAX then
      FLineCount := LINE_MAX;
  for I := 0 to FLineCount - 1 do
      FLines[I] := LINES[I];
end;

{ An explicit name inside the clause wins over the speaker; a bare 我 falls back to
  the speaker.  No name, no owner - that is a real gap, not a guess. }
function TTodoForm.FindOwner_(const Clause, Speaker: string): string;
var
  I, P, BestPos: Integer;
begin
  Result := '';
  BestPos := MaxInt;
  for I := 0 to High(NAMES) do
    begin
      P := Pos(NAMES[I], Clause);
      if (P > 0) and (P < BestPos) then
        begin
          BestPos := P;
          Result := NAMES[I];
        end;
    end;
  if Result <> '' then
      Exit;
  if Pos(ME_WORD, Clause) > 0 then
      Result := Speaker;
end;

function TTodoForm.FindDue_(const Clause: string): string;
var
  I, P, BestPos: Integer;
begin
  Result := '';
  BestPos := MaxInt;
  for I := 0 to High(DUE_WORDS) do
    begin
      P := Pos(DUE_WORDS[I], Clause);
      if (P > 0) and (P < BestPos) then
        begin
          BestPos := P;
          Result := DUE_WORDS[I];
        end;
    end;
end;

{ What is left after the deadline and the owner marker are taken out, so the column
  reads like a task rather than a sentence. }
function TTodoForm.MakeAction_(const Clause, Due: string): string;
var
  S, C: string;
  P: Integer;
begin
  S := Clause;
  { Take the deadline out, then swallow the particle it drags along:
     周四之前 / 月底前 / 三天内. }
  if (Due <> '') and (Pos(Due, S) > 0) then
    begin
      P := Pos(Due, S);
      Delete(S, P, Length(Due));
      while P <= Length(S) do
        begin
          C := CharAt_(S, P);
          if IsParticle_(C) then
              Delete(S, P, Length(C))
          else
              Break;
        end;
    end;

  { Leading separators. }
  while S <> '' do
    begin
      C := CharAt_(S, 1);
      if IsSepChar_(C) then
          Delete(S, 1, Length(C))
      else
          Break;
    end;

  { Leading 我来 / 我 / 来, compared as characters, not as bytes. }
  if Copy(S, 1, Length(LEAD_WO_LAI)) = LEAD_WO_LAI then
      Delete(S, 1, Length(LEAD_WO_LAI))
  else if Copy(S, 1, Length(LEAD_WO)) = LEAD_WO then
      Delete(S, 1, Length(LEAD_WO))
  else if Copy(S, 1, Length(LEAD_LAI)) = LEAD_LAI then
      Delete(S, 1, Length(LEAD_LAI));

  { 负责 can be followed by a comma. }
  if Copy(S, 1, Length(WORD_FUZE)) = WORD_FUZE then
    begin
      Delete(S, 1, Length(WORD_FUZE));
      if S <> '' then
        begin
          C := CharAt_(S, 1);
          if IsSepChar_(C) then
              Delete(S, 1, Length(C));
        end;
    end;

  { Trailing separators. }
  while S <> '' do
    begin
      P := LastCharStart_(S);
      C := CharAt_(S, P);
      if IsSepChar_(C) then
          Delete(S, P, Length(C))
      else
          Break;
    end;
  Result := Trim(S);
end;

function TTodoForm.Extract_: Integer;
var
  I, P, Score: Integer;
  Line, Speaker, Clause, Owner, Due, Act: string;
begin
  Result := 0;
  FCount := 0;
  for I := 0 to FLineCount - 1 do
    begin
      Line := FLines[I];
      P := Pos(SEP_COLON, Line);
      if P > 0 then
        begin
          Speaker := Copy(Line, 1, P - 1);
          Clause := Copy(Line, P + Length(SEP_COLON), MaxInt);
        end
      else
        begin
          Speaker := '';
          Clause := Line;
        end;
      Owner := FindOwner_(Clause, Speaker);
      Due := FindDue_(Clause);
      Act := MakeAction_(Clause, Due);
      Score := 0;
      if Owner <> '' then
          Inc(Score);
      if Due <> '' then
          Inc(Score);
      if Act <> '' then
          Inc(Score);
      if Score < 2 then
          Continue;
      if FCount >= ITEM_MAX then
          Break;
      FItems[FCount].Raw := Line;
      FItems[FCount].Owner := Owner;
      FItems[FCount].Due := Due;
      FItems[FCount].Action := Act;
      FItems[FCount].Score := Score;
      FItems[FCount].Complete := (Owner <> '') and (Due <> '');
      Inc(FCount);
    end;
  Result := FCount;
end;

function TTodoForm.VisibleCount: Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to FCount - 1 do
      if (not FOnlyComplete) or FItems[I].Complete then
          Inc(Result);
end;

function TTodoForm.ItemAt_(Row: Integer): Integer;
var
  I, Seen: Integer;
begin
  Result := -1;
  Seen := 0;
  for I := 0 to FCount - 1 do
    begin
      if (not FOnlyComplete) or FItems[I].Complete then
        begin
          if Seen = Row then
              Exit(I);
          Inc(Seen);
        end;
    end;
end;

function TTodoForm.DueCount_: Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to FCount - 1 do
      if FItems[I].Due <> '' then
          Inc(Result);
end;

function TTodoForm.ReadyCount_: Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to FCount - 1 do
      if FItems[I].Complete then
          Inc(Result);
end;

procedure TTodoForm.BuildUI;
begin
  // Data only: geometry, captions and event links come from the .lfm.
  FSubFull := FSubTitle.Caption;
  FSubTitle.AutoSize := False;
  FSubTitle.WordWrap := False;
  FStatusLabel.AutoSize := False;
  FStatusLabel.WordWrap := False;

  SetCard_(FLinesCap, FLinesVal, FLinesSub, '发言', '—', '会议记录行数', C_ACCENT);
  SetCard_(FItemsCap, FItemsVal, FItemsSub, '待办', '—', '至少凑齐两项的句子', C_GREEN);
  SetCard_(FDueCap, FDueVal, FDueSub, '有截止', '—', '写明时间的待办', C_AMBER);
  SetCard_(FReadyCap, FReadyVal, FReadySub, '可派发', '—', '人和时间都齐了', C_RED);

  { ssBoth would paint both bars even when nothing overflows and steal 17px. }
  FGrid.ScrollBars := ssAutoBoth;
  FGrid.ColWidths[0] := 46;
  FGrid.ColWidths[1] := 500;
  FGrid.ColWidths[2] := 110;
  FGrid.ColWidths[3] := 130;
  FGrid.ColWidths[4] := 386;
  FGrid.RowCount := 1;
  FGrid.Cells[1, 0] := '（尚未抽取）';
  FFilterButton.Caption := '只看可派发';

  RefreshKpis;
  UpdateSummary;
end;

procedure TTodoForm.SetStatus(const Text_: string);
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

procedure TTodoForm.DoHeadPaint(Sender: TObject);
const
  HEAD: array[0..4] of string = ('#', '原句', '负责人', '截止', '动作');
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
  Th := PB.Canvas.TextHeight('原');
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
      PB.Canvas.TextRect(Rect(L + 6, 0, R, PB.Height), L + 6,
        (PB.Height - Th) div 2, HEAD[I]);
    end;
  PB.Canvas.Pen.Color := C_LINE;
  PB.Canvas.MoveTo(0, PB.Height - 1);
  PB.Canvas.LineTo(PB.Width, PB.Height - 1);
end;

procedure TTodoForm.DoGridDraw(Sender: TObject; ACol, ARow: Integer;
  Rect: TRect; State: TGridDrawState);
var
  G: TStringGrid;
  Idx: Integer;
  P: TItem;
  S: string;
  Th: Integer;
begin
  if not (Sender is TStringGrid) then
      Exit;
  G := Sender as TStringGrid;
  Idx := ItemAt_(ARow);
  if Idx < 0 then
      Exit;
  P := FItems[Idx];
  if ARow = FSelRow then
      G.Canvas.Brush.Color := C_ROW_SEL
  else
      G.Canvas.Brush.Color := clWhite;
  G.Canvas.Brush.Style := bsSolid;
  G.Canvas.FillRect(Rect);
  G.Canvas.Font.Name := 'Microsoft YaHei UI';
  G.Canvas.Font.Size := 10;
  G.Canvas.Font.Style := [];
  Th := G.Canvas.TextHeight('原');

  case ACol of
    0:
      begin
        G.Canvas.Font.Color := C_MUTED;
        S := IntToStr(ARow + 1);
      end;
    1:
      begin
        G.Canvas.Font.Color := C_INK;
        S := P.Raw;
      end;
    2:
      begin
        if P.Owner = '' then
          begin
            G.Canvas.Font.Color := C_MUTED;
            S := '未指名';
          end
        else
          begin
            G.Canvas.Font.Color := C_ACCENT;
            S := P.Owner;
          end;
      end;
    3:
      begin
        if P.Due = '' then
          begin
            G.Canvas.Font.Color := C_MUTED;
            S := '未写';
          end
        else
          begin
            G.Canvas.Font.Color := C_AMBER;
            S := P.Due;
          end;
      end;
    4:
      begin
        G.Canvas.Font.Color := C_SLATE;
        S := P.Action;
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

procedure TTodoForm.DoGridSelect(Sender: TObject; Col, Row: Integer;
  var CanSelect: Boolean);
var
  Idx: Integer;
begin
  CanSelect := True;
  { The .lfm fires this while streaming RowCount, before any pass. }
  if not FReady then
      Exit;
  Idx := ItemAt_(Row);
  if Idx < 0 then
      Exit;
  FSelRow := Row;
  SetStatus(Format('原句：%s', [FItems[Idx].Raw]));
  FGrid.Invalidate;
end;

procedure TTodoForm.RefreshKpis;
begin
  SetCard_(FLinesCap, FLinesVal, FLinesSub, '发言', IntToStr(FLineCount),
    '会议记录行数', C_ACCENT);
  SetCard_(FItemsCap, FItemsVal, FItemsSub, '待办', IntToStr(FCount),
    '至少凑齐两项的句子', C_GREEN);
  SetCard_(FDueCap, FDueVal, FDueSub, '有截止', IntToStr(DueCount_),
    '写明时间的待办', C_AMBER);
  SetCard_(FReadyCap, FReadyVal, FReadySub, '可派发', IntToStr(ReadyCount_),
    '人和时间都齐了', C_RED);
end;

procedure TTodoForm.FillGrid;
var
  I, Row: Integer;
begin
  Row := 0;
  FGrid.RowCount := Max(1, VisibleCount);
  for I := 0 to FCount - 1 do
    begin
      if FOnlyComplete and (not FItems[I].Complete) then
          Continue;
      if Row >= FGrid.RowCount then
          Break;
      FGrid.Cells[0, Row] := IntToStr(Row + 1);
      FGrid.Cells[1, Row] := FItems[I].Raw;
      FGrid.Cells[2, Row] := FItems[I].Owner;
      FGrid.Cells[3, Row] := FItems[I].Due;
      FGrid.Cells[4, Row] := FItems[I].Action;
      Inc(Row);
    end;
  FSelRow := 0;
  FGrid.Invalidate;
end;

procedure TTodoForm.UpdateSummary;
begin
  if FSummaryLabel = nil then
      Exit;
  FSummaryLabel.Caption := Format('发言 %d · 待办 %d · 可派发 %d · %s · 用时 %d ms',
    [FLineCount, FCount, ReadyCount_,
     IfThenStr(FOnlyComplete, '只看可派发', '全部'), FMs]);
end;

procedure TTodoForm.DoRunClick(Sender: TObject);
var
  T64: QWord;
begin
  SetStatus('逐句抽人、抽时间、抽动作…');
  if not FReady then
      Prepare_;
  T64 := GetTickCount64;
  LoadLines;
  Extract_;
  FMs := Integer(GetTickCount64 - T64);
  RefreshKpis;
  FillGrid;
  UpdateSummary;
  SetStatus(Format('抽取完成：%d 条待办，用时 %d ms', [FCount, FMs]));
end;

procedure TTodoForm.DoExportClick(Sender: TObject);
var
  L: TStringList;
  I: Integer;
begin
  if FCount = 0 then
    begin
      SetStatus('先抽取再导出');
      Exit;
    end;
  L := TStringList.Create;
  try
    L.Add('序号,负责人,截止,动作,可派发,原句');
    for I := 0 to FCount - 1 do
        L.Add(Format('%d,"%s","%s","%s",%s,"%s"',
          [I + 1, FItems[I].Owner, FItems[I].Due, FItems[I].Action,
           IfThenStr(FItems[I].Complete, 'yes', 'no'), FItems[I].Raw]));
    L.Add(Format('合计,"发言 %d","待办 %d","","",""', [FLineCount, FCount]));
    FLastCsv := ExeSideFile('todos.csv');
    SaveUtf8Text(FLastCsv, L.Text);
    SetStatus('已导出：' + ExtractFileName(FLastCsv));
  finally
    L.Free;
  end;
end;

procedure TTodoForm.DoAllClick(Sender: TObject);
begin
  DoRunClick(nil);
  DoExportClick(nil);
  SetStatus('全流程完成：抽取 + 导出');
end;

procedure TTodoForm.DoFilterClick(Sender: TObject);
begin
  FOnlyComplete := not FOnlyComplete;
  FFilterButton.Caption := IfThenStr(FOnlyComplete, '看全部', '只看可派发');
  if FCount = 0 then
      Exit;
  FillGrid;
  UpdateSummary;
  SetStatus(Format('%s：%d 行', [IfThenStr(FOnlyComplete, '只看可派发', '全部'),
    VisibleCount]));
end;

procedure TTodoForm.DoHeaderMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if Button = mbLeft then
    begin
      ReleaseCapture;
      Perform(WM_NCLBUTTONDOWN_, HTCAPTION_, 0);
    end;
end;

procedure TTodoForm.DoFormKeyDown(Sender: TObject; var Key: Word;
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

procedure TTodoForm.DoCloseClick(Sender: TObject);
begin
  Close;
end;

procedure TTodoForm.DoFormClose(Sender: TObject; var Action: TCloseAction);
begin
  { Main form: freeing it here leaves the message loop with a dead form. }
  Action := caHide;
  Application.Terminate;
end;

procedure TTodoForm.DoFormResize(Sender: TObject);
var
  Gap, CardW, I, Rest: Integer;
  Cards: array[0..3] of TPanel;
begin
  if (FKpiLines = nil) or (ClientWidth <= 0) then
      Exit;
  Cards[0] := FKpiLines;
  Cards[1] := FKpiItems;
  Cards[2] := FKpiDue;
  Cards[3] := FKpiReady;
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
      { # / 负责人 / 截止 fixed, the two text columns share the rest 500:386. }
      FGrid.ColWidths[0] := 46;
      FGrid.ColWidths[2] := 110;
      FGrid.ColWidths[3] := 130;
      Rest := FGrid.ClientWidth - 6 - 46 - 110 - 130;
      if Rest < 320 then
          Rest := 320;
      FGrid.ColWidths[1] := Rest * 500 div 886;
      FGrid.ColWidths[4] := Rest - FGrid.ColWidths[1];
      if FHead <> nil then
        begin
          FHead.Width := FGrid.Width;
          FHead.Invalidate;
        end;
    end;

  if (FHeader <> nil) and (FCloseButton <> nil) then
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

function TTodoForm.RunSelfTest: Integer;
var
  Checks: TPortChecks;
  I, Visible: Integer;
  L: TStringList;
begin
  Checks := TPortChecks.Create;
  try
    Checks.Check('prepare', Prepare_, 'pipeline and data root');
    LoadLines;
    Checks.Check('lines', FLineCount = 14, Format('n=%d', [FLineCount]));
    Extract_;
    Checks.Check('items', FCount >= 9, Format('n=%d', [FCount]));
    Checks.Check('due', DueCount_ >= 6, Format('n=%d', [DueCount_]));
    Checks.Check('ready', ReadyCount_ >= 5, Format('n=%d', [ReadyCount_]));
    Checks.Check('owner-named', FItems[0].Owner = '张伟',
      Format('p1 owner=%s', [FItems[0].Owner]));
    Checks.Check('action', (FItems[0].Action <> '') and
      (FItems[0].Action <> FItems[0].Raw), FItems[0].Action);
    Checks.Check('due-word', FItems[0].Due = '周四', FItems[0].Due);

    Extract_;
    Checks.Check('stable', FCount >= 9, Format('n=%d', [FCount]));

    FOnlyComplete := True;
    Visible := VisibleCount;
    FillGrid;
    Checks.Check('filter', (Visible > 0) and (Visible < FCount),
      Format('visible=%d of %d', [Visible, FCount]));
    FOnlyComplete := False;
    FillGrid;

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
    Checks.Check('grid-rows', FGrid.RowCount = FCount,
      Format('rows=%d', [FGrid.RowCount]));
    UpdateSummary;
    Checks.Check('summary', Pos(SUMMARY_WORD, FSummaryLabel.Caption) > 0,
      FSummaryLabel.Caption);
    Checks.Check('header-drag', Assigned(FHeader.OnMouseDown),
      'header starts an OS move');
    for I := 0 to FCount - 1 do
        if FItems[I].Action = '' then
            Checks.Check('non-empty-action', False, Format('i%d', [I + 1]));

    FReport := Checks.Report;
    Result := Checks.FailCount;
  finally
    Checks.Free;
  end;
end;

function TTodoForm.RunClicks: Integer;
var
  L: TStringList;
begin
  Show;
  Application.ProcessMessages;
  Sleep(200);
  DoRunClick(nil);
  FSelRow := 1;
  FGrid.Invalidate;
  DoFilterClick(nil);
  FRunButton.Click;
  FCsvButton.Click;
  FAllButton.Click;
  Application.ProcessMessages;

  L := TStringList.Create;
  try
    L.Add('CLICKS=5');
    L.Add(Format('ITEMS=%d VISIBLE=%d DUE=%d READY=%d',
      [FCount, VisibleCount, DueCount_, ReadyCount_]));
    L.Add(Format('FILTER=%d CAPTION=%s', [Ord(FOnlyComplete), FFilterButton.Caption]));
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

function TTodoForm.RunResize: Integer;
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
    L.Add(Format('grid=%dx%d colsum=%d', [FGrid.Width, FGrid.Height,
      FGrid.ColWidths[0] + FGrid.ColWidths[1] + FGrid.ColWidths[2] +
      FGrid.ColWidths[3] + FGrid.ColWidths[4]]));
    L.Add(Format('card4 right=%d (client %d)', [FKpiReady.Left + FKpiReady.Width,
      ClientWidth]));
    SaveUtf8Text(ExeSideFile('resize.txt'), L.Text);
  finally
    L.Free;
  end;
  SaveFormPng(Self, ExeSideFile('resize.png'));
  Result := 0;
end;

procedure TTodoForm.Execute;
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
        L.Add(Format('lines=%d items=%d due=%d ready=%d ms=%d',
          [FLineCount, FCount, DueCount_, ReadyCount_, FMs]));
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
  SetStatus('就绪：切换过滤看可派发的还剩几条');
  Show;
  Application.ProcessMessages;
  Application.Run;
end;

procedure TTodoForm.SetupDemo;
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
