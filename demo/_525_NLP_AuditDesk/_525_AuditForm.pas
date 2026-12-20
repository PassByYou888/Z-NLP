unit _525_AuditForm;

{
  Demo 525 - an audit desk for the automatic spell fixer.

  Delphi original: S:\NLP_Demo\_525_NLP_AuditDesk\_525_AuditForm.pas.

  Input is the CSV the fixer (demo 512) wrote, shipped next to this exe as
  <exe>_spell.csv.  One row per sentence it corrected, with the edit list in
  "pos:from->to" decimal code points, positions counted in characters.

  For every edit three questions, each answer printed:

    1. is the character inside a book title 《》 or a quoted name “” 「」?
    2. does the edit turn a bigram the corpus knows into one it has never seen?
    3. is a common character being replaced by a rare one?

  Anything that trips a rule is a "suspicious" edit; rows carrying one are what
  the reviewer should open first.

  Character positions, not byte positions: the CSV stores character indices, so
  every access goes through CharAtIdx_ / CharStart_ / CharCount_ below.
}

{$MODE DELPHI}{$H+}{$codepage utf8}

interface

uses
  SysUtils, Classes, Math, Graphics, Controls, Forms, StdCtrls, ExtCtrls, Grids,
  Types, LCLType, LCLIntf,
  Z.Core, Z.PascalStrings, Z.UPascalStrings, Z.ListEngine,
  Z.NLP.Env, Z.NLP.Pipeline, Z.NLP.Tables,
  NLPDemo.Kit;

const
  WM_NCLBUTTONDOWN_ = $00A1;
  HTCAPTION_ = 2;

  ROW_MAX = 260;
  EDIT_MAX = 4000;
  FREQ_KNOWN = 30;
  CHAR_COMMON = 800;
  CHAR_RARE = 80;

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
  TEdit = record
    Pos: Integer;
    FromCp: Integer;
    ToCp: Integer;
    FromCh: string;         // one UTF-8 character, '' when the code point is 0
    ToCh: string;
    Risk: Integer;
    Why: string;
  end;

  TRow = record
    No: Integer;
    Text_: string;
    Edits: Integer;
    Bad: Integer;
    Over: Integer;
    FirstWhy: string;
  end;

  TAuditForm = class(TForm)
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

    FKpiRows: TPanel;
    FRowsCap: TLabel;
    FRowsVal: TLabel;
    FRowsSub: TLabel;
    FKpiEdits: TPanel;
    FEditsCap: TLabel;
    FEditsVal: TLabel;
    FEditsSub: TLabel;
    FKpiBad: TPanel;
    FBadCap: TLabel;
    FBadVal: TLabel;
    FBadSub: TLabel;
    FKpiBadRows: TPanel;
    FBadRowsCap: TLabel;
    FBadRowsVal: TLabel;
    FBadRowsSub: TLabel;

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
    FFreq: TNLP_CountMap;
    FFreqN: Integer;   // entries loaded, the pool exposes no cheap Count
    FReady: Boolean;
    FRows: array[0..ROW_MAX - 1] of TRow;
    FRowCount: Integer;
    FEdits: array[0..EDIT_MAX - 1] of TEdit;
    FEditCount: Integer;
    FOnlyBad: Boolean;
    FSelRow: Integer;
    FReport: string;
    FMs: Integer;
    FLastCsv: string;
    FInputCsv: string;
    FSubFull: string;
    FStatusFull: string;

    function Prepare_: Boolean;
    function LoadFreq: Boolean;
    function ParseLine(const S: string; var Fields: TStringList): Boolean;
    function ParseEdits(const S: string): Integer;
    function Known_(const W: string): Integer;
    function InsideQuote_(const Text_: string; CharPos: Integer): Boolean;
    function Judge_(var E: TEdit; const Text_: string): Integer;
    function Analyze_: Integer;
    function Measure_: Integer;
    function VisibleCount: Integer;
    function RowAt_(Row: Integer): Integer;
    function BadTotal_: Integer;
    function BadRows_: Integer;
    function QuoteRuleHits_: Integer;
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
  AuditForm: TAuditForm;

implementation

{$R *.lfm}

{ Typed string constants: an inline Chinese literal is a UnicodeString under FPC,
  so mixing it into AnsiString code silently switches from bytes to characters. }
const
  BOOK_OPEN: string = '《';
  BOOK_CLOSE: string = '》';
  QUOTE_OPEN_A: string = '“';
  QUOTE_CLOSE_A: string = '”';
  QUOTE_OPEN_B: string = '「';
  QUOTE_CLOSE_B: string = '」';
  REASON_QUOTE: string = '书名或引号内替换';
  REASON_ASCII: string = '替换了 ASCII 字符';
  REASON_RARE: string = '常用字换生僻字';
  SUMMARY_WORD: string = '可疑';

{ Bytes used by the UTF-8 character that starts at P. }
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

{ Byte offset of character number CharIdx (1 based); Length(S)+1 when past the end. }
function CharStart_(const S: string; CharIdx: Integer): Integer;
var
  P, N: Integer;
begin
  Result := Length(S) + 1;
  if CharIdx < 1 then
      Exit(1);
  P := 1;
  N := 1;
  while P <= Length(S) do
    begin
      if N = CharIdx then
          Exit(P);
      Inc(N);
      Inc(P, CharLenAt_(S, P));
    end;
end;

function CharAtIdx_(const S: string; CharIdx: Integer): string;
var
  P: Integer;
begin
  Result := '';
  P := CharStart_(S, CharIdx);
  if P > Length(S) then
      Exit;
  Result := Copy(S, P, CharLenAt_(S, P));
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

constructor TAuditForm.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  { 840k entries: the word sized bucket count leaves 100 keys per chain and cost 7.6 s; the bulk count brings that to a few per chain. }
  FFreq := TNLP_CountMap.Create(NLP_HASH_BULK);
  FFreqN := 0;
  FRowCount := 0;
  FEditCount := 0;
  FOnlyBad := False;
  FSelRow := 0;
  FReport := '';
  FReady := False;
  FMs := 0;
  FInputCsv := ExeSideFile('spell.csv');
  Caption := 'NLP 525 替换复核台';
  Application.Title := Caption;
end;

destructor TAuditForm.Destroy;
begin
  DisposeObject(FFreq);
  inherited Destroy;
end;

function TAuditForm.Prepare_: Boolean;
var
  Local: string;
begin
  Result := False;
  if FReady then
      Exit(True);
  Local := ExeFolder + 'nlp_data';
  if DirectoryExists(Local + PathDelim + 'lexicon') then
      NLP_SetDataRoot_(Local);
  FReady := DirectoryExists(Local + PathDelim + 'lexicon');
  Result := FReady;
end;

{ The frequency table is the only external evidence the desk has: 840k words with
  counts.  A missing word counts as zero, not as rare. }
function TAuditForm.LoadFreq: Boolean;
var
  Path_, Local: string;
  L: TStringList;
  I, Tab: Integer;
  Line_, W: string;
  N: Integer;
begin
  Result := False;
  if FFreqN > 0 then
      Exit(True);
  Local := ExeFolder + 'nlp_data';
  Path_ := NLP_DataPath_('lexicon\freq_all.txt');
  if not FileExists(Path_) then
    begin
      Path_ := Local + PathDelim + 'lexicon' + PathDelim + 'freq_all.txt';
      if not FileExists(Path_) then
        begin
          SetStatus('找不到词频表：' + Path_);
          Exit;
        end;
    end;
  L := TStringList.Create;
  try
    L.LoadFromFile(Path_);
    for I := 0 to L.Count - 1 do
      begin
        Line_ := L[I];
        Tab := Pos(#9, Line_);
        if Tab <= 0 then
            Continue;
        W := Copy(Line_, 1, Tab - 1);
        N := StrToIntDef(Copy(Line_, Tab + 1, MaxInt), 0);
        if W <> '' then
            FFreq.Inc_(W, N);
        Inc(FFreqN);
      end;
    Result := FFreqN > 0;
  finally
    L.Free;
  end;
end;

function TAuditForm.Known_(const W: string): Integer;
begin
  Result := 0;
  if W = '' then
      Exit;
  Result := Integer(FFreq.Get_(W));
end;

{ CSV with quoted fields and doubled quotes inside them.  Hand rolled because the
  format only has to survive this one file. }
function TAuditForm.ParseLine(const S: string; var Fields: TStringList): Boolean;
var
  I: Integer;
  InQ: Boolean;
  Cur: string;
  Q: string;
begin
  Result := False;
  Fields.Clear;
  Q := '"';
  InQ := False;
  Cur := '';
  I := 1;
  while I <= Length(S) do
    begin
      if InQ then
        begin
          if S[I] = '"' then
            begin
              if (I < Length(S)) and (S[I + 1] = '"') then
                begin
                  Cur := Cur + '"';
                  Inc(I, 2);
                  Continue;
                end;
              InQ := False;
              Inc(I);
              Continue;
            end;
          Cur := Cur + S[I];
          Inc(I);
          Continue;
        end;
      if S[I] = '"' then
        begin
          InQ := True;
          Inc(I);
          Continue;
        end;
      if S[I] = ',' then
        begin
          Fields.Add(Cur);
          Cur := '';
          Inc(I);
          Continue;
        end;
      Cur := Cur + S[I];
      Inc(I);
    end;
  Fields.Add(Cur);
  Result := Fields.Count >= 8;
end;

{ "68:28193->24230 8.43;98:24067->37096 13.78;" - decimal code points, 1 based
  character positions.  The trailing weight after each token is ignored. }
function TAuditForm.ParseEdits(const S: string): Integer;
var
  Tokens: TStringList;
  I, P1, P2, N: Integer;
  Tk, A, B: string;
begin
  Result := 0;
  Tokens := TStringList.Create;
  try
    Tokens.Delimiter := ' ';
    Tokens.StrictDelimiter := True;
    Tokens.DelimitedText := Trim(S);
    for I := 0 to Tokens.Count - 1 do
      begin
        Tk := Tokens[I];
        if Tk = '' then
            Continue;
        P1 := Pos(':', Tk);
        P2 := Pos('->', Tk);
        if (P1 <= 0) or (P2 <= P1) then
            Continue;
        A := Copy(Tk, P1 + 1, P2 - P1 - 1);
        B := Copy(Tk, P2 + 2, MaxInt);
        if FEditCount >= EDIT_MAX then
            Break;
        N := FEditCount;
        FEdits[N].Pos := StrToIntDef(Copy(Tk, 1, P1 - 1), 0);
        FEdits[N].FromCp := StrToIntDef(A, 0);
        FEdits[N].ToCp := StrToIntDef(B, 0);
        FEdits[N].FromCh := '';
        FEdits[N].ToCh := '';
        if (FEdits[N].FromCp > 0) and (FEdits[N].FromCp <= $FFFF) then
            FEdits[N].FromCh := UTF8Encode(UnicodeString(WideChar(FEdits[N].FromCp)));
        if (FEdits[N].ToCp > 0) and (FEdits[N].ToCp <= $FFFF) then
            FEdits[N].ToCh := UTF8Encode(UnicodeString(WideChar(FEdits[N].ToCp)));
        FEdits[N].Risk := 0;
        FEdits[N].Why := '';
        Inc(FEditCount);
        Inc(Result);
      end;
  finally
    Tokens.Free;
  end;
end;

{ Character walked on purpose: one byte of a UTF-8 character never equals 《 or 》. }
function TAuditForm.InsideQuote_(const Text_: string; CharPos: Integer): Boolean;
var
  I, P: Integer;
  Open, Close: Integer;
  Hit: Boolean;
  C: string;
begin
  Result := False;
  if CharPos < 1 then
      Exit;
  Open := 0;
  Close := 0;
  P := 1;
  I := 1;
  while (I < CharPos) and (P <= Length(Text_)) do
    begin
      C := Copy(Text_, P, CharLenAt_(Text_, P));
      if C = BOOK_OPEN then
          Inc(Open)
      else if C = BOOK_CLOSE then
          Inc(Close);
      Inc(P, Length(C));
      Inc(I);
    end;
  Result := Open > Close;
  if Result then
      Exit;

  Hit := False;
  P := 1;
  I := 1;
  while (I < CharPos) and (P <= Length(Text_)) do
    begin
      C := Copy(Text_, P, CharLenAt_(Text_, P));
      if (C = QUOTE_OPEN_A) or (C = QUOTE_OPEN_B) then
          Hit := True
      else if (C = QUOTE_CLOSE_A) or (C = QUOTE_CLOSE_B) then
          Hit := False;
      Inc(P, Length(C));
      Inc(I);
    end;
  Result := Hit;
end;

{ Four rules, cheapest first, each printing the reason it fired. }
function TAuditForm.Judge_(var E: TEdit; const Text_: string): Integer;
var
  Prev, Next_: string;
  Chars, C1, C2: Integer;
  W1, W2: string;
begin
  E.Risk := 0;
  E.Why := '';
  Result := 0;
  Chars := CharCount_(Text_);
  if (E.Pos < 1) or (E.Pos > Chars) then
      Exit;

  if InsideQuote_(Text_, E.Pos) then
    begin
      E.Risk := 1;
      E.Why := REASON_QUOTE;
      Exit(1);
    end;

  if (E.FromCh <> '') and (Length(E.FromCh) = 1) and (Ord(E.FromCh[1]) < 128) then
    begin
      E.Risk := 1;
      E.Why := REASON_ASCII;
      Exit(1);
    end;

  Prev := '';
  Next_ := '';
  if E.Pos > 1 then
      Prev := CharAtIdx_(Text_, E.Pos - 1);
  if E.Pos < Chars then
      Next_ := CharAtIdx_(Text_, E.Pos + 1);

  { The bigram around the edited character: known before the fix, unseen after it
    means the fix invented a word nobody writes. }
  if Prev <> '' then
    begin
      W1 := Prev + E.FromCh;
      W2 := Prev + E.ToCh;
      C1 := Known_(W1);
      C2 := Known_(W2);
      if (C1 >= FREQ_KNOWN) and (C2 < FREQ_KNOWN div 3) then
        begin
          E.Risk := 1;
          E.Why := Format('%s(%d) → %s(%d)', [W1, C1, W2, C2]);
          Exit(1);
        end;
    end;
  if Next_ <> '' then
    begin
      W1 := E.FromCh + Next_;
      W2 := E.ToCh + Next_;
      C1 := Known_(W1);
      C2 := Known_(W2);
      if (C1 >= FREQ_KNOWN) and (C2 < FREQ_KNOWN div 3) then
        begin
          E.Risk := 1;
          E.Why := Format('%s(%d) → %s(%d)', [W1, C1, W2, C2]);
          Exit(1);
        end;
    end;

  { Common character out, rare character in. }
  if (E.FromCh <> '') and (E.ToCh <> '') then
    begin
      C1 := Known_(E.FromCh);
      C2 := Known_(E.ToCh);
      if (C1 >= CHAR_COMMON) and (C2 < CHAR_RARE) then
        begin
          E.Risk := 1;
          E.Why := Format('常用字换生僻字 %s-%d → %s-%d', [E.FromCh, C1, E.ToCh, C2]);
          Exit(1);
        end;
    end;
end;

function TAuditForm.Analyze_: Integer;
var
  L: TStringList;
  Fields: TStringList;
  Line_, Head: string;
  I, J, E0, E1, Bad, Over: Integer;
begin
  Result := 0;
  FRowCount := 0;
  FEditCount := 0;
  FSelRow := 0;
  if not FileExists(FInputCsv) then
    begin
      SetStatus('找不到 512 的输出：' + ExtractFileName(FInputCsv));
      Exit;
    end;
  L := TStringList.Create;
  Fields := TStringList.Create;
  try
    L.LoadFromFile(FInputCsv);
    if L.Count = 0 then
        Exit;
    Head := L[0];
    if Pos('变更', Head) <= 0 then
      begin
        SetStatus('输入不是 512 的格式：' + ExtractFileName(FInputCsv));
        Exit;
      end;
    for I := 1 to L.Count - 1 do
      begin
        Line_ := L[I];
        if Trim(Line_) = '' then
            Continue;
        if not ParseLine(Line_, Fields) then
            Continue;
        if FRowCount >= ROW_MAX then
            Break;
        E0 := FEditCount;
        ParseEdits(Fields[7]);
        E1 := FEditCount;

        FRows[FRowCount].No := StrToIntDef(Fields[0], FRowCount + 1);
        FRows[FRowCount].Text_ := Fields[5];
        FRows[FRowCount].Edits := E1 - E0;
        Over := StrToIntDef(Fields[4], 0);
        FRows[FRowCount].Over := Over;

        Bad := 0;
        FRows[FRowCount].FirstWhy := '';
        for J := E0 to E1 - 1 do
            if Judge_(FEdits[J], FRows[FRowCount].Text_) > 0 then
              begin
                Inc(Bad);
                if FRows[FRowCount].FirstWhy = '' then
                    FRows[FRowCount].FirstWhy := Format('第 %d 字 %s→%s：%s',
                      [FEdits[J].Pos, FEdits[J].FromCh, FEdits[J].ToCh,
                       FEdits[J].Why]);
              end;
        FRows[FRowCount].Bad := Bad;
        if (FRows[FRowCount].FirstWhy = '') and (Over > 0) then
            FRows[FRowCount].FirstWhy := Format('512 自报多改 %d 处', [Over]);
        Inc(FRowCount);
      end;
  finally
    Fields.Free;
    L.Free;
  end;
  Result := FRowCount;
end;

{ One place where the clock runs, so the button, the self-test and the summary all
  report the same number. }
function TAuditForm.Measure_: Integer;
var
  T64: QWord;
begin
  T64 := GetTickCount64;
  Prepare_;
  LoadFreq;
  Result := Analyze_;
  FMs := Integer(GetTickCount64 - T64);
end;

function TAuditForm.RowAt_(Row: Integer): Integer;
var
  I, Seen: Integer;
begin
  Result := -1;
  Seen := 0;
  for I := 0 to FRowCount - 1 do
    begin
      if FOnlyBad and (FRows[I].Bad = 0) then
          Continue;
      if Seen = Row then
          Exit(I);
      Inc(Seen);
    end;
end;

function TAuditForm.VisibleCount: Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to FRowCount - 1 do
      if (not FOnlyBad) or (FRows[I].Bad > 0) then
          Inc(Result);
end;

function TAuditForm.BadTotal_: Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to FRowCount - 1 do
      Inc(Result, FRows[I].Bad);
end;

function TAuditForm.BadRows_: Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to FRowCount - 1 do
      if FRows[I].Bad > 0 then
          Inc(Result);
end;

function TAuditForm.QuoteRuleHits_: Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to FEditCount - 1 do
      if (FEdits[I].Risk > 0) and (FEdits[I].Why = REASON_QUOTE) then
          Inc(Result);
end;

procedure TAuditForm.BuildUI;
begin
  // Data only: geometry, captions and event links come from the .lfm.
  FSubFull := FSubTitle.Caption;
  FSubTitle.AutoSize := False;
  FSubTitle.WordWrap := False;
  FStatusLabel.AutoSize := False;
  FStatusLabel.WordWrap := False;

  SetCard_(FRowsCap, FRowsVal, FRowsSub, '行', '—', '512 处理过的句子', C_ACCENT);
  SetCard_(FEditsCap, FEditsVal, FEditsSub, '替换', '—', '逐字改动总数', C_GREEN);
  SetCard_(FBadCap, FBadVal, FBadSub, '可疑替换', '—', '命中一条复核规则', C_AMBER);
  SetCard_(FBadRowsCap, FBadRowsVal, FBadRowsSub, '可疑行', '—', '需要人工看一眼', C_RED);

  FGrid.ScrollBars := ssAutoBoth;
  FGrid.ColWidths[0] := 56;
  FGrid.ColWidths[1] := 430;
  FGrid.ColWidths[2] := 66;
  FGrid.ColWidths[3] := 66;
  FGrid.ColWidths[4] := 66;
  FGrid.ColWidths[5] := 488;
  FGrid.RowCount := 1;
  FGrid.Cells[1, 0] := '（尚未复核）';
  FFilterButton.Caption := '只看可疑';

  SetStatus('输入：' + ExtractFileName(FInputCsv));
  RefreshKpis;
  UpdateSummary;
end;

procedure TAuditForm.SetStatus(const Text_: string);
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

procedure TAuditForm.DoHeadPaint(Sender: TObject);
const
  HEAD: array[0..5] of string = ('行', '原句', '替换', '可疑', '多改', '首次可疑点');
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
      { The three number columns read right aligned in the rows, so do the titles. }
      if (I >= 2) and (I <= 4) then
          PB.Canvas.TextRect(Rect(L, 0, R - 6, PB.Height),
            R - 6 - PB.Canvas.TextWidth(HEAD[I]),
            (PB.Height - Th) div 2, HEAD[I])
      else
          PB.Canvas.TextRect(Rect(L + 6, 0, R, PB.Height), L + 6,
            (PB.Height - Th) div 2, HEAD[I]);
    end;
  PB.Canvas.Pen.Color := C_LINE;
  PB.Canvas.MoveTo(0, PB.Height - 1);
  PB.Canvas.LineTo(PB.Width, PB.Height - 1);
end;

procedure TAuditForm.DoGridDraw(Sender: TObject; ACol, ARow: Integer;
  Rect: TRect; State: TGridDrawState);
var
  G: TStringGrid;
  Idx: Integer;
  P: TRow;
  S: string;
  Th, R2: Integer;
begin
  if not (Sender is TStringGrid) then
      Exit;
  G := Sender as TStringGrid;
  Idx := RowAt_(ARow);
  if Idx < 0 then
      Exit;
  P := FRows[Idx];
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
  R2 := Rect.Right - 6;

  case ACol of
    0:
      begin
        G.Canvas.Font.Color := C_MUTED;
        S := IntToStr(P.No);
      end;
    1:
      begin
        G.Canvas.Font.Color := C_INK;
        S := P.Text_;
      end;
    2:
      begin
        G.Canvas.Font.Color := C_SLATE;
        S := IntToStr(P.Edits);
      end;
    3:
      begin
        if P.Bad > 0 then
            G.Canvas.Font.Color := C_RED
        else
            G.Canvas.Font.Color := C_GREEN;
        S := IntToStr(P.Bad);
      end;
    4:
      begin
        if P.Over > 0 then
            G.Canvas.Font.Color := C_AMBER
        else
            G.Canvas.Font.Color := C_MUTED;
        S := IntToStr(P.Over);
      end;
    5:
      begin
        if P.Bad > 0 then
            G.Canvas.Font.Color := C_RED
        else
            G.Canvas.Font.Color := C_MUTED;
        if P.FirstWhy = '' then
            S := ''
        else
            S := P.FirstWhy;
      end;
  else
    S := '';
  end;

  G.Canvas.Brush.Style := bsClear;
  if (ACol >= 2) and (ACol <= 4) then
      G.Canvas.TextRect(Rect, R2 - G.Canvas.TextWidth(S),
        Rect.Top + ((Rect.Bottom - Rect.Top) - Th) div 2, S)
  else
      G.Canvas.TextRect(Rect, Rect.Left + 6,
        Rect.Top + ((Rect.Bottom - Rect.Top) - Th) div 2,
        Fit_(G.Canvas, S, Rect.Right - Rect.Left - 12));
  G.Canvas.Pen.Color := C_LINE;
  G.Canvas.MoveTo(Rect.Left, Rect.Bottom - 1);
  G.Canvas.LineTo(Rect.Right, Rect.Bottom - 1);
end;

procedure TAuditForm.DoGridSelect(Sender: TObject; Col, Row: Integer;
  var CanSelect: Boolean);
var
  Idx: Integer;
begin
  CanSelect := True;
  { The .lfm fires this while streaming RowCount, before any pass. }
  if not FReady then
      Exit;
  Idx := RowAt_(Row);
  if Idx < 0 then
      Exit;
  FSelRow := Row;
  SetStatus(Format('行 %d · 替换 %d · 可疑 %d · %s',
    [FRows[Idx].No, FRows[Idx].Edits, FRows[Idx].Bad,
     IfThenStr(FRows[Idx].FirstWhy = '', '无', FRows[Idx].FirstWhy)]));
  FGrid.Invalidate;
end;

procedure TAuditForm.RefreshKpis;
begin
  SetCard_(FRowsCap, FRowsVal, FRowsSub, '行', IntToStr(FRowCount),
    '512 处理过的句子', C_ACCENT);
  SetCard_(FEditsCap, FEditsVal, FEditsSub, '替换', IntToStr(FEditCount),
    '逐字改动总数', C_GREEN);
  SetCard_(FBadCap, FBadVal, FBadSub, '可疑替换', IntToStr(BadTotal_),
    '命中一条复核规则', C_AMBER);
  SetCard_(FBadRowsCap, FBadRowsVal, FBadRowsSub, '可疑行', IntToStr(BadRows_),
    '需要人工看一眼', C_RED);
end;

procedure TAuditForm.FillGrid;
var
  I, Row: Integer;
begin
  Row := 0;
  FGrid.RowCount := Max(1, VisibleCount);
  for I := 0 to FRowCount - 1 do
    begin
      if FOnlyBad and (FRows[I].Bad = 0) then
          Continue;
      if Row >= FGrid.RowCount then
          Break;
      FGrid.Cells[0, Row] := IntToStr(FRows[I].No);
      FGrid.Cells[1, Row] := FRows[I].Text_;
      FGrid.Cells[2, Row] := IntToStr(FRows[I].Edits);
      FGrid.Cells[3, Row] := IntToStr(FRows[I].Bad);
      FGrid.Cells[4, Row] := IntToStr(FRows[I].Over);
      FGrid.Cells[5, Row] := FRows[I].FirstWhy;
      Inc(Row);
    end;
  FSelRow := 0;
  FGrid.Invalidate;
end;

procedure TAuditForm.UpdateSummary;
begin
  if FSummaryLabel = nil then
      Exit;
  FSummaryLabel.Caption := Format('行 %d · 替换 %d · 可疑 %d · %s · 用时 %d ms',
    [FRowCount, FEditCount, BadTotal_,
     IfThenStr(FOnlyBad, '只看可疑', '全部'), FMs]);
end;

procedure TAuditForm.DoRunClick(Sender: TObject);
var
  T64: QWord;
begin
  SetStatus('读 512 的输出，逐处复核…');
  Measure_;
  RefreshKpis;
  FillGrid;
  UpdateSummary;
  SetStatus(Format('复核完成：%d 行 %d 处替换，用时 %d ms', [FRowCount, FEditCount, FMs]));
end;

procedure TAuditForm.DoExportClick(Sender: TObject);
var
  L: TStringList;
  I: Integer;
begin
  if FRowCount = 0 then
    begin
      SetStatus('先复核再导出');
      Exit;
    end;
  L := TStringList.Create;
  try
    L.Add('序号,替换数,可疑数,多改,首次可疑点,原句');
    for I := 0 to FRowCount - 1 do
        L.Add(Format('%d,%d,%d,%d,"%s","%s"',
          [FRows[I].No, FRows[I].Edits, FRows[I].Bad, FRows[I].Over,
           FRows[I].FirstWhy, FRows[I].Text_]));
    L.Add(Format('合计,"行 %d","替换 %d","来源 512","",""',
      [FRowCount, FEditCount]));
    FLastCsv := ExeSideFile('audit.csv');
    SaveUtf8Text(FLastCsv, L.Text);
    SetStatus('已导出：' + ExtractFileName(FLastCsv));
  finally
    L.Free;
  end;
end;

procedure TAuditForm.DoAllClick(Sender: TObject);
begin
  DoRunClick(nil);
  DoExportClick(nil);
  SetStatus('全流程完成：复核 + 导出');
end;

procedure TAuditForm.DoFilterClick(Sender: TObject);
begin
  FOnlyBad := not FOnlyBad;
  FFilterButton.Caption := IfThenStr(FOnlyBad, '看全部', '只看可疑');
  if FRowCount = 0 then
      Exit;
  FillGrid;
  UpdateSummary;
  SetStatus(Format('%s：%d 行', [IfThenStr(FOnlyBad, '只看可疑', '全部'), VisibleCount]));
end;

procedure TAuditForm.DoHeaderMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if Button = mbLeft then
    begin
      ReleaseCapture;
      Perform(WM_NCLBUTTONDOWN_, HTCAPTION_, 0);
    end;
end;

procedure TAuditForm.DoFormKeyDown(Sender: TObject; var Key: Word;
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

procedure TAuditForm.DoCloseClick(Sender: TObject);
begin
  Close;
end;

procedure TAuditForm.DoFormClose(Sender: TObject; var Action: TCloseAction);
begin
  { Main form: freeing it here leaves the message loop with a dead form. }
  Action := caHide;
  Application.Terminate;
end;

procedure TAuditForm.DoFormResize(Sender: TObject);
var
  Gap, CardW, I, Rest: Integer;
  Cards: array[0..3] of TPanel;
begin
  if (FKpiRows = nil) or (ClientWidth <= 0) then
      Exit;
  Cards[0] := FKpiRows;
  Cards[1] := FKpiEdits;
  Cards[2] := FKpiBad;
  Cards[3] := FKpiBadRows;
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
      FGrid.ColWidths[0] := 56;
      FGrid.ColWidths[2] := 66;
      FGrid.ColWidths[3] := 66;
      FGrid.ColWidths[4] := 66;
      Rest := FGrid.ClientWidth - 6 - 56 - 66 * 3;
      if Rest < 320 then
          Rest := 320;
      { 原句 430 : 首次可疑点 488 }
      FGrid.ColWidths[1] := Rest * 430 div 918;
      FGrid.ColWidths[5] := Rest - FGrid.ColWidths[1];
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

function TAuditForm.RunSelfTest: Integer;
var
  Checks: TPortChecks;
  Visible, Bad, BadRows: Integer;
  L: TStringList;
begin
  Checks := TPortChecks.Create;
  try
    Checks.Check('prepare', Prepare_, 'data root');
    Measure_;
    Checks.Check('freq', FFreqN > 500000, Format('n=%d', [FFreqN]));
    Checks.Check('input', FileExists(FInputCsv), ExtractFileName(FInputCsv));
    Checks.Check('rows', FRowCount >= 150, Format('n=%d', [FRowCount]));
    Checks.Check('edits', FEditCount >= 100, Format('n=%d', [FEditCount]));

    Bad := BadTotal_;
    BadRows := BadRows_;
    Checks.Check('bad', Bad >= 1, Format('n=%d', [Bad]));
    Checks.Check('bad-rows', BadRows >= 1, Format('n=%d', [BadRows]));
    Checks.Check('book-title', QuoteRuleHits_ >= 1,
      Format('quote hits=%d', [QuoteRuleHits_]));
    Checks.Check('row-cap', FRowCount <= ROW_MAX, Format('n=%d <= %d',
      [FRowCount, ROW_MAX]));

    FOnlyBad := True;
    Visible := VisibleCount;
    FillGrid;
    Checks.Check('filter', (Visible > 0) and (Visible <= FRowCount),
      Format('visible=%d of %d', [Visible, FRowCount]));
    FOnlyBad := False;
    FillGrid;

    DoExportClick(nil);
    Checks.Check('export', FileExists(FLastCsv), ExtractFileName(FLastCsv));
    L := TStringList.Create;
    try
      L.LoadFromFile(FLastCsv);
      Checks.Check('csv-rows', L.Count = FRowCount + 2, Format('lines=%d', [L.Count]));
    finally
      L.Free;
    end;

    RefreshKpis;
    FillGrid;
    Checks.Check('grid-rows', FGrid.RowCount = VisibleCount,
      Format('rows=%d', [FGrid.RowCount]));
    UpdateSummary;
    Checks.Check('summary', Pos(SUMMARY_WORD, FSummaryLabel.Caption) > 0,
      FSummaryLabel.Caption);
    Checks.Check('header-drag', Assigned(FHeader.OnMouseDown),
      'header starts an OS move');
    Checks.Check('char-index', CharAtIdx_('今天天气', 2) = '天',
      'character addressing');
    Checks.Check('quote-walk', InsideQuote_(BOOK_OPEN + '书名' + BOOK_CLOSE + '后续', 3),
      'position 3 sits inside the title');

    FReport := Checks.Report;
    Result := Checks.FailCount;
  finally
    Checks.Free;
  end;
end;

function TAuditForm.RunClicks: Integer;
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
    L.Add(Format('ROWS=%d VISIBLE=%d BAD=%d BADROWS=%d',
      [FRowCount, VisibleCount, BadTotal_, BadRows_]));
    L.Add(Format('FILTER=%d CAPTION=%s', [Ord(FOnlyBad), FFilterButton.Caption]));
    L.Add('CSV=' + ExtractFileName(FLastCsv));
    L.Add('STATUS=' + FStatusLabel.Caption);
    L.Add(Format('GRID w=%d clientw=%d colsum=%d', [FGrid.Width, FGrid.ClientWidth,
      FGrid.ColWidths[0] + FGrid.ColWidths[1] + FGrid.ColWidths[2] +
      FGrid.ColWidths[3] + FGrid.ColWidths[4] + FGrid.ColWidths[5]]));
    SaveUtf8Text(ExeSideFile('clicks.txt'), L.Text);
  finally
    L.Free;
  end;
  SaveFormPng(Self, ExeSideFile('clicks.png'));
  Result := 0;
end;

function TAuditForm.RunResize: Integer;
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
      FGrid.ColWidths[3] + FGrid.ColWidths[4] + FGrid.ColWidths[5]]));
    L.Add(Format('card4 right=%d (client %d)', [FKpiBadRows.Left + FKpiBadRows.Width,
      ClientWidth]));
    SaveUtf8Text(ExeSideFile('resize.txt'), L.Text);
  finally
    L.Free;
  end;
  SaveFormPng(Self, ExeSideFile('resize.png'));
  Result := 0;
end;

procedure TAuditForm.Execute;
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
        L.Add(Format('rows=%d edits=%d bad=%d badrows=%d ms=%d',
          [FRowCount, FEditCount, BadTotal_, BadRows_, FMs]));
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
  SetStatus('就绪：切到只看可疑，逐条核对');
  Show;
  Application.ProcessMessages;
  Application.Run;
end;

procedure TAuditForm.SetupDemo;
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
