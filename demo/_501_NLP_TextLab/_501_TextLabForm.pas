unit _501_TextLabForm;

{
  Demo 501 - text lab, Lazarus/LCL edition.

  Ported from S:\NLP_Demo\_501_NLP_TextLab\_501_TextLabVclForm.pas.  The window
  is the same window: a dark header band with the title, the usage line and the
  column legend; a command row (载入语料 / 重建分析 / 清空列表 / 删除选中 /
  导出 CSV / 退出); a filter row with the source-mode combo; a report-style list
  on the left, a detail memo on the right behind a splitter; one status line.

  What changed, and why:
    - VCL controls became the LCL equivalents one for one; the layout lives in
      _501_TextLabForm.lfm, never in code.
    - TFileOpenDialog is Vista-only in the VCL build; LCL offers
      TSelectDirectoryDialog, wrapped once in NLPDemo.Kit.PickFolder.
    - Z.NLP.DemoUI compiles to an empty stub on FPC by design, so the readable
      palette and the PNG capture come from NLPDemo.Kit instead.
    - TEncoding.UTF8 is replaced by NLPDemo.Kit.SaveUtf8Text: measured on this
      machine, an FPC string already holds UTF-8 bytes and UTF8Encode would
      double-encode them.
    - The proportional resize keeper of the VCL build is gone: anchors and the
      aligned panels do that job here, which is what a person resizing the
      window actually exercises.

  Controls keep the names they had, so the .lfm and this unit read like the
  original and a future diff stays meaningful.
}

{$MODE DELPHI}{$H+}

interface

uses
  SysUtils, Classes, Math, StrUtils, Types, LCLType, LCLIntf,
  Forms, Controls, StdCtrls, ExtCtrls, ComCtrls, Graphics, Dialogs,
  NLPDemo.Kit,
  _501_TextLabCore,
  Z.NLP.Env, Z.NLP.Corpus, Z.NLP.Sentiment;

const
  DEMO_CODE = '501';
  MAX_DOCS = 400;

type
  TDocSummary = record
    Analyzed: Boolean;
    Chars: Integer;
    Tokens: Integer;
    Keywords: string;
    Polarity: string;
    Score: Double;
    Hits: Integer;
    Detail: string;
  end;

  TTextLabForm = class(TForm)
  published
    { Every control is declared in _501_TextLabForm.lfm and streamed at load
      time, so the layout is something a person opens in the IDE and edits. }
    pnlHead: TPanel;
    lblHeadTitle: TLabel;
    lblHeadUsage: TLabel;
    lblHeadCols: TLabel;
    pnlTop: TPanel;
    btnLoad: TButton;
    btnRebuild: TButton;
    btnClear: TButton;
    btnRowDrop: TButton;
    btnExport: TButton;
    btnExit: TButton;
    pnlFilter: TPanel;
    lblFilter: TLabel;
    edFilter: TEdit;
    btnSearch: TButton;
    btnShowAll: TButton;
    lblMode: TLabel;
    cbMode: TComboBox;
    pnlInfo: TPanel;
    pnlDetail: TPanel;
    lblDetailCap: TLabel;
    memDetail: TMemo;
    splDetail: TSplitter;
    lstDocs: TListView;

    { LCL resolves the names written in the .lfm through published method RTTI
      exactly like the VCL streamer did; a private handler raises
      "Invalid property value" while the form loads. }
    procedure FormClose(Sender: TObject; var Action: TCloseAction);
    procedure DoResize(Sender: TObject);
    procedure DoLoadClick(Sender: TObject);
    procedure DoModeChange(Sender: TObject);
    procedure DoRebuildClick(Sender: TObject);
    procedure DoClearClick(Sender: TObject);
    procedure DoRowDropClick(Sender: TObject);
    procedure DoSaveClick(Sender: TObject);
    procedure DoShutdownClick(Sender: TObject);
    procedure DoFilterClick(Sender: TObject);
    procedure DoFilterClearClick(Sender: TObject);
    procedure DoListItemSelect(Sender: TObject; Item: TListItem;
      Selected: Boolean);
    procedure DoListDblClick(Sender: TObject);
  private
    FCore: TTextLabCore;
    FStats: array of TDocSummary;
    FLoaded: Integer;
    FVisible: array of Integer;
    FDeleted: TStringList;
    FReady: Boolean;
    FSourceName: string;
    FStatusText: string;
    FAnalyzeTimer: TTimer;
    FAnalyzePos: Integer;
    FAnalyzeTotal: Integer;

    function LoadSourceK(const Kind: TNLP_Load_Kind; const Arg_: string): Boolean;
    function LoadDefault: Boolean;
    function LoadFrom(const FileName: string): Boolean;
    procedure AnalyzeDoc(const Index: Integer);
    procedure AnalyzeAll;
    procedure StartAnalyzeAll;
    procedure AnalyzeTick(Sender: TObject);
    procedure FinishAnalyzeNow;
    function BuildDetail(const Index: Integer): string;
    procedure RebuildVisible;
    procedure RefillList;
    procedure UpdateItem(const Item: TListItem; const Index: Integer);
    function SelectedDoc: Integer;
    procedure ShowDoc(const Index: Integer);
    procedure SetStatus(const Text: string);
    procedure ClearStats;
    function ColumnText(const Index: Integer; const Col: Integer): string;
    function ExportCsv(const FileName: string): Boolean;
    procedure Execute;
    function RunSelfTest: Integer;
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
    procedure SetupDemo;
  end;

var
  TextLabForm: TTextLabForm;

implementation

{$R *.lfm}

{ The core formats keywords one per line, which is right for the detail memo and
  wrong for a grid cell or a CSV record: a raw line break inside a quoted field
  splits one document into several rows, and the list view shows the value as a
  squat block.  The column and the CSV therefore use this one-line projection,
  while BuildDetail keeps the readable multi-line form. }
function KeywordsOneLine(const S: string): string;
var
  T: string;
begin
  { CR/LF are handled separately so a CRLF pair becomes one separator, not two;
    the double spaces are the indent the core puts in front of every entry. }
  T := StringReplace(S, #13, '', [rfReplaceAll]);
  T := StringReplace(T, #10, ' / ', [rfReplaceAll]);
  while Pos('  ', T) > 0 do
      T := StringReplace(T, '  ', ' ', [rfReplaceAll]);
  T := Trim(T);
  { Trim above ate the trailing space, so the leftover separator is ' /' (two
    characters), not ' / '. }
  while (Length(T) >= 2) and (Copy(T, Length(T) - 1, 2) = ' /') do
      Delete(T, Length(T) - 1, 2);
  Result := Trim(T);
end;

constructor TTextLabForm.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  FCore := TTextLabCore.Create;
  FDeleted := TStringList.Create;
  FDeleted.Duplicates := dupIgnore;
  FDeleted.Sorted := True;
end;

destructor TTextLabForm.Destroy;
begin
  FDeleted.Free;
  FCore.Free;
  inherited Destroy;
end;

procedure TTextLabForm.SetupDemo;
begin
  { The window content itself is streamed from the .lfm; only the readable
    palette, the label metrics fix and the initial status text are applied
    here. }
  ApplyReadablePalette(Self);
  FixLabelMetrics(Self);
  FReady := False;
  SetStatus('就绪：点「载入语料」读取数据，或直接点「重建分析」。');
  Execute;
end;

procedure TTextLabForm.FormClose(Sender: TObject; var Action: TCloseAction);
begin
  Action := caFree;
  Application.Terminate;
end;

procedure TTextLabForm.DoShutdownClick(Sender: TObject);
begin
  Close;
end;

procedure TTextLabForm.DoModeChange(Sender: TObject);
begin
  case cbMode.ItemIndex of
    0: SetStatus('语料来源=单文件：点「载入语料」选一个 txt');
    1: SetStatus('语料来源=目录：点「载入语料」选目录，递归载入 *.txt');
  else
      SetStatus('语料来源=内置：数据根 \corpus，直接点「载入语料」');
  end;
end;

procedure TTextLabForm.DoLoadClick(Sender: TObject);
var
  FileName, Dir: string;
begin
  case cbMode.ItemIndex of
    0:
      begin
        if not PickOpenFile(Self, '选择语料文件',
          'Text corpus (*.txt)|*.txt|All files (*.*)|*.*', FileName) then
            Exit;
        LoadSourceK(lkFile, FileName);
      end;
    1:
      begin
        if not PickFolder(Self, '选择语料目录（递归载入 *.txt）', Dir) then
            Exit;
        LoadSourceK(lkDir, Dir);
      end;
  else
      LoadSourceK(lkBuiltIn, 'corpus');
  end;
end;

{ Shared tail for all three sources: pipeline, load, then the same table and
  analysis reset the file path already used.  Keeping one copy means a new
  source cannot quietly skip the stats reset. }
function TTextLabForm.LoadSourceK(const Kind: TNLP_Load_Kind;
  const Arg_: string): Boolean;
var
  Report: string;
begin
  Result := False;
  if not FCore.InitPipeline(Report) then
    begin
      SetStatus('分词资源未就绪：' + Report);
      Exit;
    end;
  FLoaded := FCore.LoadSource(Kind, Arg_, MAX_DOCS, Report);
  if FLoaded <= 0 then
    begin
      SetStatus('没有可用行：' + Report);
      EvidenceNote('load failed arg=' + Arg_ + ' ' + Report);
      Exit;
    end;
  EvidenceNote(Format('load kind=%d arg=%s docs=%d', [Ord(Kind), Arg_, FLoaded]));
  FSourceName := ExtractFileName(FCore.SourceFile);
  if FSourceName = '' then
      FSourceName := 'built-in';
  FDeleted.Clear;
  FReady := True;
  SetLength(FStats, FLoaded);
  ClearStats;
  RebuildVisible;
  StartAnalyzeAll;
  SetStatus(Report);
  Result := True;
end;

function TTextLabForm.LoadDefault: Boolean;
var
  Report: string;
begin
  Result := False;
  if not FCore.InitPipeline(Report) then
    begin
      SetStatus('分词资源未就绪：' + Report);
      Exit;
    end;
  { 默认走“内置数据根”这一路：界面一打开，第三种载入方式就已经被验证过。
    Arg 是数据根下的相对路径，单文件与目录都支持；这里取自带的长篇语料，
    自检里按内容过滤才有稳定的样本。 }
  FLoaded := FCore.LoadSource(lkBuiltIn, 'corpus\clean_sentiment_pos.txt',
    MAX_DOCS, Report);
  if FLoaded <= 0 then
    begin
      SetStatus('内置语料为空：' + Report);
      Exit;
    end;
  FSourceName := 'built-in corpus';
  FDeleted.Clear;
  FReady := True;
  SetLength(FStats, FLoaded);
  ClearStats;
  RebuildVisible;
  StartAnalyzeAll;
  SetStatus(Report);
  Result := True;
end;

function TTextLabForm.LoadFrom(const FileName: string): Boolean;
var
  Report: string;
begin
  Result := False;
  if not FCore.InitPipeline(Report) then
    begin
      SetStatus('分词资源未就绪：' + Report);
      Exit;
    end;
  FLoaded := FCore.LoadCorpus(FileName, MAX_DOCS, Report);
  if FLoaded <= 0 then
    begin
      SetStatus('文件没有可用行：' + Report);
      Exit;
    end;
  FSourceName := ExtractFileName(FileName);
  FDeleted.Clear;
  FReady := True;
  SetLength(FStats, FLoaded);
  ClearStats;
  RebuildVisible;
  StartAnalyzeAll;
  Result := True;
end;

procedure TTextLabForm.ClearStats;
var
  I: Integer;
begin
  for I := 0 to Length(FStats) - 1 do
      FStats[I] := Default(TDocSummary);
end;

procedure TTextLabForm.AnalyzeDoc(const Index: Integer);
var
  Tokens, Detail, KeyDetail, SentDetail: string;
  R: TNLP_SentimentResult;
  S: TDocSummary;
begin
  if (Index < 0) or (Index >= FLoaded) then
      Exit;
  if FStats[Index].Analyzed then
      Exit;
  S := Default(TDocSummary);
  S.Chars := Length(FCore.DocText(Index));
  S.Tokens := FCore.SegmentDoc(Index, Tokens, Detail);
  FCore.KeywordsDoc(Index, 6, KeyDetail);
  S.Keywords := KeywordsOneLine(KeyDetail);
  R := FCore.SentimentDoc(Index, SentDetail);
  S.Polarity := R.Polarity.Text;
  S.Score := R.Score;
  S.Hits := R.Hits;
  S.Detail := '';
  S.Analyzed := True;
  FStats[Index] := S;
end;

procedure TTextLabForm.AnalyzeAll;
var
  I: Integer;
begin
  if FAnalyzeTimer <> nil then
      FAnalyzeTimer.Enabled := False;
  if not FReady then
    begin
      if not LoadDefault then Exit;
    end;
  SetStatus(Format('正在分析 %d 行，请稍候...', [Length(FVisible)]));
  pnlInfo.Update;
  for I := 0 to Length(FVisible) - 1 do
      AnalyzeDoc(FVisible[I]);
  RefillList;
  SetStatus(Format('重建完成：%d 行', [Length(FVisible)]));
end;

procedure TTextLabForm.StartAnalyzeAll;
begin
  if not FReady then
    begin
      if not LoadDefault then Exit;
    end;
  if FAnalyzeTimer = nil then
    begin
      FAnalyzeTimer := TTimer.Create(Self);
      FAnalyzeTimer.Interval := 50;
      FAnalyzeTimer.OnTimer := AnalyzeTick;
    end;
  FAnalyzePos := 0;
  FAnalyzeTotal := Length(FVisible);
  FAnalyzeTimer.Enabled := True;
  SetStatus(Format('正在分析 0/%d 行...', [FAnalyzeTotal]));
  AnalyzeTick(nil);
end;

procedure TTextLabForm.AnalyzeTick(Sender: TObject);
const
  BATCH = 8;
var
  I, StartPos, K: Integer;
begin
  if (not FReady) or (FAnalyzeTimer = nil) then
      Exit;
  if FAnalyzeTotal <> Length(FVisible) then
    begin
      FAnalyzeTotal := Length(FVisible);
      if FAnalyzePos > FAnalyzeTotal then
          FAnalyzePos := FAnalyzeTotal;
    end;
  StartPos := FAnalyzePos;
  I := 0;
  while (I < BATCH) and (FAnalyzePos < FAnalyzeTotal) do
    begin
      AnalyzeDoc(FVisible[FAnalyzePos]);
      Inc(FAnalyzePos);
      Inc(I);
    end;
  for K := StartPos to FAnalyzePos - 1 do
      if (K >= 0) and (K < lstDocs.Items.Count) and (K < Length(FVisible)) then
          UpdateItem(lstDocs.Items[K], FVisible[K]);
  if FAnalyzePos >= FAnalyzeTotal then
    begin
      FAnalyzeTimer.Enabled := False;
      SetStatus(Format('分析完成：%d 行', [FAnalyzeTotal]));
    end
  else
      SetStatus(Format('正在分析 %d/%d 行...', [FAnalyzePos, FAnalyzeTotal]));
end;

procedure TTextLabForm.FinishAnalyzeNow;
begin
  if FAnalyzeTimer <> nil then
      FAnalyzeTimer.Enabled := False;
  while FAnalyzePos < FAnalyzeTotal do
    begin
      AnalyzeDoc(FVisible[FAnalyzePos]);
      Inc(FAnalyzePos);
    end;
  RefillList;
end;

procedure TTextLabForm.RebuildVisible;
var
  I: Integer;
  Include: Boolean;
  Needle: string;
begin
  SetLength(FVisible, 0);
  Needle := Trim(edFilter.Text);
  for I := 0 to FLoaded - 1 do
    begin
      if FDeleted.IndexOf(IntToStr(I)) >= 0 then
          Continue;
      Include := (Needle = '') or (Pos(Needle, FCore.DocText(I)) > 0);
      if Include then
        begin
          SetLength(FVisible, Length(FVisible) + 1);
          FVisible[Length(FVisible) - 1] := I;
        end;
    end;
  RefillList;
  if (FAnalyzeTimer <> nil) and FAnalyzeTimer.Enabled then
    begin
      FAnalyzePos := 0;
      FAnalyzeTotal := Length(FVisible);
    end;
end;

procedure TTextLabForm.RefillList;
var
  I: Integer;
  Item: TListItem;
begin
  lstDocs.Items.BeginUpdate;
  try
    lstDocs.Items.Clear;
    for I := 0 to Length(FVisible) - 1 do
      begin
        Item := lstDocs.Items.Add;
        Item.Data := Pointer(PtrInt(FVisible[I] + 1));
        UpdateItem(Item, FVisible[I]);
      end;
  finally
    lstDocs.Items.EndUpdate;
  end;
  if lstDocs.Items.Count > 0 then
    begin
      lstDocs.ItemIndex := 0;
      lstDocs.Selected := lstDocs.Items[0];
      ShowDoc(FVisible[0]);
    end
  else
      memDetail.Lines.Clear;
end;

procedure TTextLabForm.UpdateItem(const Item: TListItem;
  const Index: Integer);
var
  S: TDocSummary;
  T: string;
begin
  if (Item = nil) or (Index < 0) or (Index >= FLoaded) then
      Exit;
  S := FStats[Index];
  Item.Caption := IntToStr(Index + 1);
  while Item.SubItems.Count < 6 do
      Item.SubItems.Add('');
  if S.Analyzed then
    begin
      Item.SubItems[0] := IntToStr(S.Chars);
      Item.SubItems[1] := IntToStr(S.Tokens);
      Item.SubItems[2] := S.Keywords;
      Item.SubItems[3] := S.Polarity;
      Item.SubItems[4] := FormatFloat('0.000', S.Score);
    end
  else
    begin
      Item.SubItems[0] := IntToStr(Length(FCore.DocText(Index)));
      Item.SubItems[1] := '';
      Item.SubItems[2] := '';
      Item.SubItems[3] := '';
      Item.SubItems[4] := '';
    end;
  T := FCore.DocText(Index);
  if Length(T) > 80 then
      T := Copy(T, 1, 80) + '…';
  Item.SubItems[5] := T;
end;

function TTextLabForm.SelectedDoc: Integer;
begin
  Result := -1;
  if (lstDocs.ItemIndex >= 0) and (lstDocs.ItemIndex < Length(FVisible)) then
      Result := FVisible[lstDocs.ItemIndex];
end;

function TTextLabForm.BuildDetail(const Index: Integer): string;
var
  Tokens, Detail, KeyDetail, SentDetail: string;
  R: TNLP_SentimentResult;
begin
  if (Index < 0) or (Index >= FLoaded) then
    begin
      Result := '';
      Exit;
    end;
  AnalyzeDoc(Index);
  FCore.SegmentDoc(Index, Tokens, Detail);
  FCore.KeywordsDoc(Index, 6, KeyDetail);
  R := FCore.SentimentDoc(Index, SentDetail);
  Result :=
    '原文：' + FCore.DocText(Index) + sLineBreak + sLineBreak +
    '分词：' + Detail + sLineBreak + Tokens + sLineBreak + sLineBreak +
    '关键词：' + KeyDetail + sLineBreak + sLineBreak +
    '情感：' + SentDetail;
end;

procedure TTextLabForm.ShowDoc(const Index: Integer);
begin
  if (Index < 0) or (Index >= FLoaded) then
      Exit;
  AnalyzeDoc(Index);
  memDetail.Lines.Text := BuildDetail(Index);
  memDetail.SelStart := 0;
end;

procedure TTextLabForm.DoListItemSelect(Sender: TObject; Item: TListItem;
  Selected: Boolean);
begin
  if Selected and (Item <> nil) and (Item.Data <> nil) then
    begin
      ShowDoc(PtrInt(Item.Data) - 1);
      UpdateItem(Item, PtrInt(Item.Data) - 1);
    end;
end;

procedure TTextLabForm.DoListDblClick(Sender: TObject);
begin
  if SelectedDoc >= 0 then
      ShowDoc(SelectedDoc);
end;

procedure TTextLabForm.DoRebuildClick(Sender: TObject);
begin
  if not FReady then
    begin
      if not LoadDefault then Exit;
    end;
  StartAnalyzeAll;
end;

procedure TTextLabForm.DoClearClick(Sender: TObject);
begin
  lstDocs.Items.Clear;
  memDetail.Lines.Clear;
  SetLength(FVisible, 0);
  SetStatus('列表已清空；“载入语料”或“重建分析”可恢复。');
end;

procedure TTextLabForm.DoRowDropClick(Sender: TObject);
var
  Index: Integer;
begin
  Index := SelectedDoc;
  if Index < 0 then
    begin
      SetStatus('请先在列表中选择一行。');
      Exit;
    end;
  FDeleted.Add(IntToStr(Index));
  RebuildVisible;
  SetStatus(Format('已从当前列表删除第 %d 行（可重新载入恢复）', [Index + 1]));
end;

procedure TTextLabForm.DoSaveClick(Sender: TObject);
var
  Dlg: TSaveDialog;
  FileName: string;
begin
  Dlg := TSaveDialog.Create(Self);
  try
    Dlg.Filter := 'CSV (*.csv)|*.csv';
    Dlg.FileName := ExeBase + '_result.csv';
    if not Dlg.Execute then Exit;
    FileName := Dlg.FileName;
  finally
    Dlg.Free;
  end;
  if ExportCsv(FileName) then
      SetStatus('已导出：' + FileName)
  else
      SetStatus('导出失败：没有可写出的行');
end;

function TTextLabForm.ColumnText(const Index: Integer;
  const Col: Integer): string;
var
  S: TDocSummary;
begin
  Result := '';
  if (Index < 0) or (Index >= FLoaded) then Exit;
  S := FStats[Index];
  case Col of
    0: Result := IntToStr(Index + 1);
    1: Result := IntToStr(S.Chars);
    2: Result := IntToStr(S.Tokens);
    3: Result := S.Keywords;
    4: Result := S.Polarity;
    5: Result := FormatFloat('0.000', S.Score);
    6: Result := FCore.DocText(Index);
  end;
end;

function TTextLabForm.ExportCsv(const FileName: string): Boolean;
var
  I: Integer;
  Row, Body: string;
  S: TDocSummary;

  function Esc_(const V: string): string;
  begin
    Result := StringReplace(V, '"', '''', [rfReplaceAll]);
  end;

begin
  Result := False;
  if Length(FVisible) = 0 then Exit;
  Body := '"序号","字符","词数","关键词","情感","强度","原文"' + sLineBreak;
  for I := 0 to Length(FVisible) - 1 do
    begin
      AnalyzeDoc(FVisible[I]);
      S := FStats[FVisible[I]];
      Row := Format('"%d","%d","%d","%s","%s","%s","%s"',
        [FVisible[I] + 1, S.Chars, S.Tokens, Esc_(S.Keywords),
         S.Polarity, FormatFloat('0.000', S.Score),
         Esc_(FCore.DocText(FVisible[I]))]);
      Body := Body + Row + sLineBreak;
    end;
  Result := SaveUtf8Text(FileName, Body);
end;

procedure TTextLabForm.DoFilterClick(Sender: TObject);
begin
  if FReady then
      RebuildVisible;
end;

procedure TTextLabForm.DoFilterClearClick(Sender: TObject);
begin
  edFilter.Text := '';
  if FReady then
      RebuildVisible;
end;

procedure TTextLabForm.DoResize(Sender: TObject);
begin
  { The aligned panels follow the window by themselves; the status text has to
    be re-trimmed because it carries a full data path. }
  if pnlTop <> nil then
      pnlTop.Realign;
  if pnlInfo <> nil then
      SetStatusText(pnlInfo, FStatusText);
end;

procedure TTextLabForm.SetStatus(const Text: string);
begin
  FStatusText := Text;
  SetStatusText(pnlInfo, Text);
end;

procedure TTextLabForm.Execute;
var
  ShotFile: string;
begin
  if HasArg('--selftest') then
    begin
      RunSelfTest;
      Halt(0);
    end;
  ShotFile := ArgValue('--shot=');
  if (ShotFile <> '') or HasArg('--shot') then
    begin
      Show;
      Application.ProcessMessages;
      LoadDefault;
      FinishAnalyzeNow;
      Application.ProcessMessages;
      if ShotFile = '' then
          ShotFile := ExeSideFile('screen.png');
      SaveFormPng(Self, ShotFile);
      Halt(0);
    end;
  Show;
  Application.ProcessMessages;
  Screen.Cursor := crHourGlass;
  try
    LoadDefault;
  finally
    Screen.Cursor := crDefault;
  end;
  Application.Run;
end;

function TTextLabForm.RunSelfTest: Integer;
var
  L: TStringList;
  Pass, Fail, Before, After: Integer;
  DetailLen: Integer;
  Shot: string;
  Csv: string;
  Ok: Boolean;

  procedure Check(const Name: string; const AOk: Boolean; const ADetail: string);
  begin
    if AOk then Inc(Pass) else Inc(Fail);
    L.Add(Format('%s  %s  %s', [IfThen(AOk, 'PASS', 'FAIL'), Name, ADetail]));
  end;

begin
  L := TStringList.Create;
  Pass := 0;
  Fail := 0;
  try
    Ok := LoadDefault;
    if Ok then
        FinishAnalyzeNow;
    Check('corpus_load', Ok and (FLoaded > 0), 'docs=' + IntToStr(FLoaded));
    Check('list_filled', lstDocs.Items.Count > 0, 'items=' + IntToStr(lstDocs.Items.Count));
    Check('list_columns', lstDocs.Columns.Count = 7, 'cols=' + IntToStr(lstDocs.Columns.Count));

    AnalyzeDoc(0);
    Check('segment_doc0', FStats[0].Tokens > 0, 'tokens=' + IntToStr(FStats[0].Tokens));
    Check('keyword_doc0', FStats[0].Keywords <> '', FStats[0].Keywords);
    Check('sentiment_doc0', FStats[0].Polarity <> '', 'polarity=' + FStats[0].Polarity);

    ShowDoc(0);
    DetailLen := Length(memDetail.Lines.Text);
    Check('detail_filled', DetailLen > 20, 'chars=' + IntToStr(DetailLen));

    Before := lstDocs.Items.Count;
    edFilter.Text := '杜拉';
    RebuildVisible;
    Check('filter_works', (lstDocs.Items.Count > 0) and (lstDocs.Items.Count < Before),
      'filtered=' + IntToStr(lstDocs.Items.Count) + '/' + IntToStr(Before));
    edFilter.Text := '';
    RebuildVisible;

    Before := lstDocs.Items.Count;
    if lstDocs.Items.Count > 0 then
      begin
        lstDocs.ItemIndex := 0;
        lstDocs.Selected := lstDocs.Items[0];
        DoRowDropClick(nil);
      end;
    After := lstDocs.Items.Count;
    Check('delete_row', (Before > 0) and (After = Before - 1),
      IntToStr(Before) + '->' + IntToStr(After));

    DoClearClick(nil);
    Check('clear_list', lstDocs.Items.Count = 0, 'items=' + IntToStr(lstDocs.Items.Count));

    LoadDefault;
    FinishAnalyzeNow;
    Check('reload_after_clear', lstDocs.Items.Count > 0,
      'items=' + IntToStr(lstDocs.Items.Count));

    { 三种载入方式各跑一遍：同一套界面、同一套分析，只换来源。
      目录用例指向 corpus\dir_demo：它有两个文件、其中一个是子目录，递归语义
      一样被验证，但不会把 industry 那几十 MB 语料读进来——那会把自检拖成
      好几分钟并吃掉 1 GB 内存，等于用一个不可重复的用例换一个可重复的结论。 }
    Ok := LoadSourceK(lkDir, NLP_DataPath_('corpus\dir_demo'));
    if Ok then FinishAnalyzeNow;
    Check('source_dir_recursive', Ok and (FLoaded >= 3) and (lstDocs.Items.Count >= 3),
      'docs=' + IntToStr(FLoaded));
    Ok := LoadSourceK(lkFile, NLP_DataPath_('corpus\doc_tech.txt'));
    if Ok then FinishAnalyzeNow;
    Check('source_single_file', Ok and (FLoaded > 0), 'docs=' + IntToStr(FLoaded));
    Ok := LoadSourceK(lkBuiltIn, 'corpus\doc_sport.txt');
    if Ok then FinishAnalyzeNow;
    Check('source_built_in', Ok and (FLoaded > 0), 'docs=' + IntToStr(FLoaded));
    LoadDefault;
    FinishAnalyzeNow;

    Csv := ExeSideFile('result.csv');
    Check('csv_export', ExportCsv(Csv), Csv);
    Check('csv_exists', FileExists(Csv), Csv);

    Shot := ExeSideFile('screen.png');
    Show;
    Application.ProcessMessages;
    Sleep(120);
    Check('screenshot', SaveFormPng(Self, Shot), Shot);

    L.Add(Format('CHECKS=%d PASS=%d FAIL=%d', [Pass + Fail, Pass, Fail]));
    L.Add('TOTAL_FAIL=' + IntToStr(Fail));
    L.Add('result=' + IfThen(Fail = 0, 'PASS', 'FAIL'));
    SaveUtf8Text(ExeSideFile('selftest.txt'), L.Text);
    EvidenceNote(Format('selftest checks=%d pass=%d fail=%d', [Pass + Fail, Pass, Fail]));
    Result := Fail;
  finally
    L.Free;
  end;
end;

end.
