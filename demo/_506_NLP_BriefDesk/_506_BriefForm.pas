unit _506_BriefForm;

{
  Demo 506 - long text briefing, the visible half.  Lazarus / LCL, Chinese UI.

  Ported from S:\NLP_Demo\_506_NLP_BriefDesk\_506_BriefForm.pas (VCL).

  The window is the workflow:
     载入长文    pull 85 long real reviews out of the sentiment corpus
     生成简报    keywords + three or four sentences per document
     关键词统计  which terms keep recurring across the whole batch
     导出 CSV    the brief is a deliverable, not a screen
     全流程      the three steps in order

  The grid is one row per document: length, sentence count, how many sentences
  survived, the compression actually achieved, the keyword set and the opening of
  the brief.  Clicking a row puts the full brief and the whole source in the pane
  below - an operator checking one complaint needs both, side by side.

  Port notes
    * TFlatButton -> TButton; the skin unit and _506_Simple/_506_Support are gone,
      the Kit supplies the shared helpers.
    * TThread.Sleep -> Sleep, TStopwatch -> DateUtils inside the core, and
      TStringList.IndexOf is replaced by an exact comparison walk: the first
      IndexOf in a process that has not entered the LCL message loop throws
      EOSError 6 (invalid handle) because it goes through the localised
      AnsiCompareText.  Same landmine as demo 502.
    * Every artefact is written beside the exe with the exe name as prefix, no
      absolute path anywhere.
}

{$MODE DELPHI}{$H+}

interface

uses
  Classes, SysUtils, Forms, Controls, StdCtrls, Graphics, Grids, LCLType,
  NLPDemo.Kit,
  _506_BriefCore,
  Z.Core, Z.PascalStrings, Z.UPascalStrings, Z.ListEngine;

type
  TBriefForm = class(TForm)
    FTitleLabel: TLabel;
    FHeadline: TLabel;
    FStatusLabel: TLabel;
    FListLabel: TLabel;
    FGridLabel: TLabel;
    FDetailLabel: TLabel;
    FSummaryLabel: TLabel;
    FCloseButton: TButton;
    FLoadButton: TButton;
    FBriefButton: TButton;
    FKeysButton: TButton;
    FExportButton: TButton;
    FRunAllButton: TButton;
    FListMemo: TMemo;
    FGrid: TStringGrid;
    FDetailMemo: TMemo;
    FInfoMemo: TMemo;
    procedure DoFormClose(Sender: TObject; var Action: TCloseAction);
    procedure DoCloseClick(Sender: TObject);
    procedure DoLoadClick(Sender: TObject);
    procedure DoBriefClick(Sender: TObject);
    procedure DoKeysClick(Sender: TObject);
    procedure DoExportClick(Sender: TObject);
    procedure DoRunAllClick(Sender: TObject);
    procedure DoGridSelect(Sender: TObject; Col, Row: Integer; var CanSelect: Boolean);
  private
    FCore: TBriefCore;
    FReport: string;
    FLastCsv: string;
    FShownRow: Integer;
    procedure BuildUI;
    procedure SetStatus(const Text: string);
    procedure ShowList;
    procedure ShowRows;
    procedure ShowSummary(const Extra: string);
    procedure ShowDetail(const Row: Integer);
    procedure RunLoad;
    procedure RunBrief;
    procedure RunKeys;
    procedure RunExport;
    function RunSelfTest: Integer;
    function SaveGridShot(const FileName: string): Boolean;
    procedure CaptureShot(const ShotFile: string);
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
    procedure SetupDemo;
    procedure Execute;
  end;

var
  BriefForm: TBriefForm;

implementation

{$R *.lfm}

const
  GridColumns = 8;
  ColIndex = 0;
  ColOrigin = 1;
  ColChars = 2;
  ColSentences = 3;
  ColPicked = 4;
  ColCompress = 5;
  ColKeywords = 6;
  ColSummary = 7;
  { Cells clip silently, so each text column gets a budget that leaves the
    ellipsis visible instead of cutting a character in half.  The budget is in
    characters: Copy() counts bytes under FPC, so a byte budget would split a
    Chinese character and the cell would show a replacement glyph. }
  KeywordChars = 9;
  SummaryChars = 13;
  { 20 characters is what the 470 pixel list memo holds next to the row prefix;
    a longer budget made every line end under the right edge of the memo. }
  ListChars = 20;

{ First MaxChars characters of an UTF-8 string.  Walks the lead byte of every
  character so the cut always lands on a character boundary; nothing is decoded,
  which keeps the platform encoding question out of the picture. }
function Utf8Head_(const S: string; const MaxChars: Integer): string;
var
  i, n, lead: Integer;
begin
  i := 1;
  n := 0;
  while (i <= Length(S)) and (n < MaxChars) do
    begin
      lead := Ord(S[i]);
      if lead < $80 then
          Inc(i)
      else if (lead and $E0) = $C0 then
          Inc(i, 2)
      else if (lead and $F0) = $E0 then
          Inc(i, 3)
      else
          Inc(i, 4);
      Inc(n);
    end;
  if i > Length(S) then
      Result := S
  else
      Result := Copy(S, 1, i - 1);
end;

{ True when the string holds more characters than the budget, i.e. when the
  caller should append an ellipsis. }
function HasMore_(const S: string; const MaxChars: Integer): Boolean;
begin
  Result := Utf8Head_(S, MaxChars) <> S;
end;

{ Two digit row number.  Hand written because the zero fill flag of
  Format('%02d') did not survive the Chinese literal in the source demo. }
function Pad2_(const Value_: Integer): string;
begin
  Result := IntToStr(Value_);
  if Length(Result) < 2 then
      Result := '0' + Result;
end;

{ Count plain substring hits.  Overlapping hits are not interesting for the
  "how often does this keyword occur" line, so the search always resumes past the
  whole match. }
function Occurrences_(const Hay_: string; const Needle_: string): Integer;
var
  at: Integer;
begin
  Result := 0;
  if (Needle_ = '') or (Hay_ = '') then
      Exit;
  at := Pos(Needle_, Hay_);
  while at > 0 do
    begin
      Inc(Result);
      at := Pos(Needle_, Hay_, at + Length(Needle_));
    end;
end;

{ True when the same string appears at an earlier index.  TStringList.IndexOf is
  deliberately avoided: before the LCL message loop runs it goes through the
  localised comparison and raises EOSError 6 (invalid handle), which is exactly
  how demo 502 died on its first selftest. }
function DupBefore_(const List: TStringList; const Index: Integer): Boolean;
var
  i: Integer;
begin
  Result := False;
  for i := 0 to Index - 1 do
    if List[i] = List[Index] then
        Exit(True);
end;

{ Exact membership test over a token list.  IndexOf is avoided on purpose: it
  routes through the localised comparison and dies before the message loop. }
function HasToken_(const Tokens: TListPascalString; const Term_: string): Boolean;
var
  i: Integer;
begin
  Result := False;
  for i := 0 to Tokens.Count - 1 do
    if string(Tokens[i]) = Term_ then
        Exit(True);
end;

constructor TBriefForm.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  FCore := TBriefCore.Create;
  FReport := '';
  FLastCsv := '';
  FShownRow := -1;
end;

destructor TBriefForm.Destroy;
begin
  FCore.Free;
  inherited Destroy;
end;

procedure TBriefForm.SetupDemo;
var
  initReport: string;
begin
  { Window first: the init below reads a 30 MB lexicon, and a demo that shows nothing for half a minute reads as a crashed process. }
  Paint_Before_Load_(Self);
  FCore.Init(initReport);
  BuildUI;
  FixLabelMetrics(Self);
  { The .lfm numbers were computed once for the default window size; this pins
    them to the edges so dragging the window reflows instead of scattering cards. }
  Anchor_Desk_Layout_(Self);
  ApplyReadablePalette(Self);
  SetStatus('数据就绪：' + initReport);
  { Hand over to the command line dispatcher.  Without this the program loads
    the tables, returns from SetupDemo and exits 0 with no artefacts at all -
    which reads as "the demo does nothing". }
  Execute;
end;

procedure TBriefForm.BuildUI;
begin
  FGrid.ColCount := GridColumns;
  FGrid.ColWidths[ColIndex] := 40;
  FGrid.ColWidths[ColOrigin] := 46;
  FGrid.ColWidths[ColChars] := 46;
  FGrid.ColWidths[ColSentences] := 46;
  FGrid.ColWidths[ColPicked] := 56;
  FGrid.ColWidths[ColCompress] := 62;
  FGrid.ColWidths[ColKeywords] := 168;
  FGrid.ColWidths[ColSummary] := 262;
  FGrid.Cells[ColIndex, 0] := '序号';
  FGrid.Cells[ColOrigin, 0] := '来源';
  FGrid.Cells[ColChars, 0] := '字数';
  FGrid.Cells[ColSentences, 0] := '句数';
  FGrid.Cells[ColPicked, 0] := '摘要句';
  FGrid.Cells[ColCompress, 0] := '压缩比';
  FGrid.Cells[ColKeywords, 0] := '关键词';
  FGrid.Cells[ColSummary, 0] := '摘要开头';
  FGrid.RowCount := 2;

  FInfoMemo.Lines.BeginUpdate;
  try
    FInfoMemo.Lines.Clear;
    FInfoMemo.Lines.Add('Demo 506 - 长文简报：一百条长评读不完，但要点读得完。每篇只留三四句原句，再给出六个关键词，外加“压缩到几成”这个数字。');
    FInfoMemo.Lines.Add('「载入长文」从 sentiment_pos / sentiment_neg 原始语料里筛出 280 字以上、至少四个句末标点的真实长评，等间隔各取 60 / 25 条（共 85 篇）。语料是陌生人写的，断句残缺、通篇没有句号的情况都有，所以简报必须扛得住脏数据。');
    FInfoMemo.Lines.Add('「生成简报」每篇先切句（。！？；与换行），丢弃短于 8 字的碎片；按 idf 权重给每句打分并除以 token 数的平方根（长句不能靠长取胜），首句加一个小加成；贪心取最强句，与已选句重叠超过阈值视为重复跳过；最后按原文顺序输出——简报要像原文，不能像打分表。');
    FInfoMemo.Lines.Add('    预算是字数的 30%（不低于 60 字），不是句子数的 30%：一篇只有四句的长评，留三句等于没压缩。Z.NLP.Summary 的 SummarizeChars_ 按字符预算挑句，长句超预算就换下一句，至少留一句。');
    FInfoMemo.Lines.Add('    抽取式而不是生成式：印出来的每一句都是作者自己写的句子，不会凭空造出一条投诉。切句与打分放在库里的 Z.NLP.Summary，所有调用方拿到同一个答案。');
    FInfoMemo.Lines.Add('    关键词来自流水线现成的关键词阶段（TF-IDF，已带 idf 表，一个字的虚词被拒），这里不重复实现。');
    FInfoMemo.Lines.Add('「关键词统计」把所有文档的关键词汇总成一张热词表：哪些词在几十篇里反复当关键词，就是这批文本真正在说的事。');
    FInfoMemo.Lines.Add('「导出 CSV」写 exe 同目录的 <exe>_brief.csv（UTF-8 带 BOM），含序号、来源、字数、句数、摘要句数、压缩比、关键词、摘要全文。');
    FInfoMemo.Lines.Add('「全流程」= 载入长文 -> 生成简报 -> 导出 CSV。自动化：--selftest 写 selftest/screen/preview；--clicks 真实按下五个按钮；--shot 只截图；三种模式写完自动退出。');
  finally
    FInfoMemo.Lines.EndUpdate;
  end;
end;

procedure TBriefForm.SetStatus(const Text: string);
begin
  FStatusLabel.Caption := Text;
  FStatusLabel.Update;
end;

procedure TBriefForm.ShowList;
var
  i: Integer;
  head, line: string;
begin
  FListMemo.Lines.BeginUpdate;
  try
    FListMemo.Lines.Clear;
    FListLabel.Caption := Format('文档清单：%d 条（点右边表格的行看该篇简报）',
      [Length(FCore.Docs)]);
    for i := 0 to High(FCore.Docs) do
      begin
        head := StringReplace(FCore.Docs[i].Text_, #13, ' ', [rfReplaceAll]);
        head := StringReplace(head, #10, ' ', [rfReplaceAll]);
        head := Utf8Head_(head, ListChars) + IfThenStr(HasMore_(head, ListChars), '...', '');
        line := Format('%s | %s | %d字 | %s', [Pad2_(FCore.Docs[i].Index),
          FCore.Docs[i].Origin, FCore.Docs[i].Chars, head]);
        FListMemo.Lines.Add(line);
      end;
  finally
    FListMemo.Lines.EndUpdate;
  end;
end;

procedure TBriefForm.ShowRows;
var
  i, j2, keywordCount: Integer;
  head, keys: string;
  names: TStringList;
begin
  if Length(FCore.Docs) = 0 then
    begin
      FGrid.RowCount := 2;
      FGrid.Cells[ColIndex, 1] := '';
      Exit;
    end;
  FGrid.RowCount := Length(FCore.Docs) + 1;
  names := TStringList.Create;
  try
    names.Delimiter := BRIEF_PART_SEP;
    names.StrictDelimiter := True;
    for i := 0 to Length(FCore.Docs) - 1 do
      begin
        FGrid.Cells[ColIndex, i + 1] := IntToStr(FCore.Docs[i].Index);
        FGrid.Cells[ColOrigin, i + 1] := FCore.Docs[i].Origin;
        FGrid.Cells[ColChars, i + 1] := IntToStr(FCore.Docs[i].Chars);
        FGrid.Cells[ColSentences, i + 1] := IntToStr(FCore.Docs[i].Sentences);
        FGrid.Cells[ColPicked, i + 1] := IntToStr(FCore.Docs[i].Picked);
        FGrid.Cells[ColCompress, i + 1] := Format('%.1f%%', [FCore.Docs[i].Compress]);
        { The cell shows the first three terms; the detail pane shows all of them
          with the weight.  Joining with a comma keeps the cell readable, while
          the raw space separated list would clip mid word. }
        names.DelimitedText := FCore.Docs[i].KeyList;
        keywordCount := names.Count;
        keys := '';
        for j2 := 0 to keywordCount - 1 do
          begin
            if j2 >= 3 then
              begin
                keys := keys + '…';
                break;
              end;
            if keys <> '' then
                keys := keys + '、';
            keys := keys + names[j2];
          end;
        keys := Utf8Head_(keys, KeywordChars) + IfThenStr(HasMore_(keys, KeywordChars), '…', '');
        FGrid.Cells[ColKeywords, i + 1] := keys;
        head := Utf8Head_(FCore.Docs[i].Summary, SummaryChars) + IfThenStr(HasMore_(FCore.Docs[i].Summary, SummaryChars), '...', '');
        FGrid.Cells[ColSummary, i + 1] := head;
      end;
  finally
    names.Free;
  end;
  ShowDetail(0);
end;

procedure TBriefForm.ShowDetail(const Row: Integer);
var
  doc: TBriefDoc;
  keys: TStringList;
begin
  if (Row < 0) or (Row > High(FCore.Docs)) then
    begin
      FDetailMemo.Lines.Clear;
      FShownRow := -1;
      Exit;
    end;
  doc := FCore.Docs[Row];
  FShownRow := Row;
  FDetailMemo.Lines.BeginUpdate;
  try
    FDetailMemo.Lines.Clear;
    FDetailMemo.Lines.Add(Format('【%s %s · %d 字 · %d 句 -> 留 %d 句 · 压缩 %.1f%%】',
      [Pad2_(doc.Index), doc.Origin, doc.Chars, doc.Sentences, doc.Picked, doc.Compress]));
    if doc.Keywords <> '' then
      begin
        keys := TStringList.Create;
        try
          keys.Delimiter := BRIEF_PART_SEP;
          keys.StrictDelimiter := True;
          keys.DelimitedText := doc.KeyList;
          FDetailMemo.Lines.Add('关键词（首位权重 ' + Format('%.2f', [doc.TopWeight]) + '）：' +
            StringReplace(doc.Keywords, ' ', ' · ', [rfReplaceAll]));
          if keys.Count > 0 then
              FDetailMemo.Lines.Add('首位关键词在全文出现 ' +
                IntToStr(Occurrences_(doc.Text_, keys[0])) + ' 次');
        finally
          keys.Free;
        end;
      end
    else
        FDetailMemo.Lines.Add('关键词：无');
    FDetailMemo.Lines.Add('简报：' + doc.Summary);
    FDetailMemo.Lines.Add('原文：' + doc.Text_);
    { Keep the caret at the top: a selected row must not scroll the pane to a
      position the reader did not ask for. }
    FDetailMemo.SelStart := 0;
  finally
    FDetailMemo.Lines.EndUpdate;
  end;
end;

procedure TBriefForm.ShowSummary(const Extra: string);
begin
  if Length(FCore.Docs) = 0 then
    begin
      FSummaryLabel.Caption := '汇总：尚未载入文档' + Extra;
      Exit;
    end;
  FSummaryLabel.Caption := Format(
    '汇总：%d 篇 · 原文 %s 字 -> 简报 %s 字 · 压缩比 %.1f%% · 热词 %d 个 · 用时 %d ms%s',
    [Length(FCore.Docs), FormatFloat('#,##0', FCore.TotalChars),
     FormatFloat('#,##0', FCore.TotalSummaryChars), FCore.AvgCompress,
     FCore.KeywordCount, FCore.Ms, Extra]);
end;

procedure TBriefForm.RunLoad;
var
  detail: string;
  n: Integer;
begin
  SetStatus('正在读取语料…');
  n := FCore.LoadDocs(detail);
  ShowList;
  ShowRows;
  ShowSummary('');
  if n = 0 then
      SetStatus('载入失败：' + detail)
  else
      SetStatus(Format('已载入 %d 篇长文（%s），点「生成简报」', [n, detail]));
end;

procedure TBriefForm.RunBrief;
var
  detail: string;
  n: Integer;
begin
  if Length(FCore.Docs) = 0 then
    begin
      SetStatus('还没有文档，先按「载入长文」');
      Exit;
    end;
  SetStatus('正在为每篇生成简报…');
  n := FCore.BuildAll(detail);
  ShowRows;
  ShowSummary('');
  if n = 0 then
      SetStatus('简报失败：' + detail)
  else
      SetStatus(Format('简报完成：%d 篇，用时 %d ms，压缩比 %.1f%%',
        [n, FCore.Ms, FCore.AvgCompress]));
end;

procedure TBriefForm.RunKeys;
var
  lines: TStringList;
  i, n: Integer;
  text: string;
begin
  if Length(FCore.Docs) = 0 then
    begin
      SetStatus('还没有文档，先按「载入长文」');
      Exit;
    end;
  if FCore.KeywordCount = 0 then
    begin
      SetStatus('还没有简报，先按「生成简报」');
      Exit;
    end;
  lines := TStringList.Create;
  try
    n := FCore.TopKeywords(24, lines);
    text := '';
    for i := 0 to lines.Count - 1 do
      begin
        if i > 0 then
            text := text + '、';
        text := text + StringReplace(lines[i], #9, '(', [rfReplaceAll]) + ')';
      end;
    SetStatus(Format('热词表（前 %d 个，括号内是出现在几篇）：%s', [n, text]));
  finally
    lines.Free;
  end;
  ShowSummary('');
end;

procedure TBriefForm.RunExport;
var
  detail: string;
begin
  if Length(FCore.Docs) = 0 then
    begin
      SetStatus('还没有文档，先按「载入长文」');
      Exit;
    end;
  FLastCsv := ExeSideFile('brief.csv');
  if FCore.ExportCsv(FLastCsv, detail) then
      SetStatus('已导出：' + ExtractFileName(FLastCsv))
  else
      SetStatus('导出失败：' + detail);
end;

procedure TBriefForm.DoLoadClick(Sender: TObject);
begin
  RunLoad;
end;

procedure TBriefForm.DoBriefClick(Sender: TObject);
begin
  RunBrief;
end;

procedure TBriefForm.DoKeysClick(Sender: TObject);
begin
  RunKeys;
end;

procedure TBriefForm.DoExportClick(Sender: TObject);
begin
  RunExport;
end;

procedure TBriefForm.DoRunAllClick(Sender: TObject);
begin
  RunLoad;
  Application.ProcessMessages;
  RunBrief;
  Application.ProcessMessages;
  RunExport;
end;

procedure TBriefForm.DoCloseClick(Sender: TObject);
begin
  Close;
end;

procedure TBriefForm.DoFormClose(Sender: TObject; var Action: TCloseAction);
begin
  { The window is the application's main form.  Hiding it and letting the message
    loop end is what actually closes the program; freeing it here leaves the loop
    holding a dead form, which reads as "the close button does nothing". }
  Action := caHide;
  Application.Terminate;
end;

procedure TBriefForm.DoGridSelect(Sender: TObject; Col, Row: Integer;
  var CanSelect: Boolean);
begin
  CanSelect := True;
  if (Row >= 1) and (Row - 1 <= High(FCore.Docs)) then
      ShowDetail(Row - 1);
end;

function TBriefForm.SaveGridShot(const FileName: string): Boolean;
var
  Crop: TBitmap;
begin
  Result := False;
  Crop := TBitmap.Create;
  try
    Crop.Width := FGrid.Width;
    Crop.Height := FGrid.Height;
    FGrid.PaintTo(Crop.Canvas, 0, 0);
    Result := SaveBitmapPng(Crop, FileName);
  finally
    Crop.Free;
  end;
end;

procedure TBriefForm.CaptureShot(const ShotFile: string);
begin
  Show;
  Application.ProcessMessages;
  Sleep(200);
  if not SaveFormPng(Self, ShotFile) then
      Halt(1);
  Hide;
  Halt(0);
end;

function TBriefForm.RunSelfTest: Integer;
var
  Checks: TPortChecks;
  csv, firstTerm, offenders: string;
  wideDoc: TUPascalString;
  lines, names: TStringList;
  i, j, bad: Integer;
  badKeywords, badSource, badOrder, badDup, badCompress: Integer;
  pieces: TStringList;
  tokens: TListPascalString;
  lastPos, at, topRows: Integer;
  speedOK, mathOK: Boolean;
begin
  Checks := TPortChecks.Create;
  pieces := TStringList.Create;
  names := TStringList.Create;
  lines := nil;
  try
    Checks.Check('pipeline-ready', FCore.Ready, Format('ready=%s stop_words=%d idf_terms=%d',
      [BoolToStr(FCore.Ready, True), FCore.Pipeline.Load.StopWords,
       FCore.Pipeline.Load.IdfTerms]));

    RunLoad;
    Checks.Check('docs-loaded', Length(FCore.Docs) = BRIEF_DOCS,
      Format('docs=%d expected=%d', [Length(FCore.Docs), BRIEF_DOCS]));

    bad := 0;
    for i := 0 to High(FCore.Docs) do
        if FCore.Docs[i].Chars < BRIEF_MIN_CHARS then
            Inc(bad);
    Checks.Check('docs-long-enough', bad = 0, Format('violations=%d min_chars=%d',
      [bad, BRIEF_MIN_CHARS]));

    RunBrief;
    Checks.Check('briefed-all', Length(FCore.Docs) > 0,
      Format('docs=%d ms=%d compress=%.1f%%',
       [Length(FCore.Docs), FCore.Ms, FCore.AvgCompress]));

    bad := 0;
    for i := 0 to High(FCore.Docs) do
        if FCore.Docs[i].Sentences < BRIEF_MIN_SENTENCES then
            Inc(bad);
    Checks.Check('sentences-split', bad = 0, Format('docs_with_less_than_%d_sentences=%d',
      [BRIEF_MIN_SENTENCES, bad]));

    names.Delimiter := BRIEF_PART_SEP;
    names.StrictDelimiter := True;
    badKeywords := 0;
    for i := 0 to High(FCore.Docs) do
      begin
        names.DelimitedText := FCore.Docs[i].KeyList;
        if names.Count < 4 then
            Inc(badKeywords);
      end;
    Checks.Check('keywords-present', badKeywords = 0,
      Format('docs_with_fewer_than_4_keywords=%d', [badKeywords]));

    { A keyword that is not one of the document's own tokens would be an invented
      term, and an invented term in a brief is worse than no keyword.  Comparing
      against the raw string would fail for honest reasons: the tokenizer folds
      traditional variants through its character dictionary and lowercases ASCII,
      so "劉基" arrives as "刘基" and "Land" as "land".  The document's token list
      is therefore the only fair reference. }
    badKeywords := 0;
    offenders := '';
    tokens := TListPascalString.Create;
    try
      for i := 0 to High(FCore.Docs) do
        begin
          wideDoc := FCore.Docs[i].Text_;
          FCore.Pipeline.Tokenize_(wideDoc, tokens);
          names.DelimitedText := FCore.Docs[i].KeyList;
          for j := 0 to names.Count - 1 do
            begin
              if not HasToken_(tokens, names[j]) then
                begin
                  Inc(badKeywords);
                  { Three examples, so a failure report says what is wrong
                    instead of only how many. }
                  if offenders = '' then
                      offenders := Format('%d:%s', [FCore.Docs[i].Index, names[j]])
                  else if Length(offenders) < 60 then
                      offenders := offenders + Format(' %d:%s', [FCore.Docs[i].Index, names[j]]);
                end;
            end;
          tokens.Clear;
        end;
    finally
      DisposeObject(tokens);
    end;
    Checks.Check('keywords-in-source', badKeywords = 0,
      Format('keywords_not_in_document_tokens=%d %s', [badKeywords, offenders]));

    bad := 0;
    for i := 0 to High(FCore.Docs) do
        if (FCore.Docs[i].Picked < 1) or (FCore.Docs[i].Picked > BRIEF_MAX_PICK) then
            Inc(bad);
    { At least one sentence and never more than the cap: a budget can force a
      single sentence when the strongest one is long, and that is allowed. }
    Checks.Check('summary-size', bad = 0, Format('violations=%d range=1..%d',
      [bad, BRIEF_MAX_PICK]));

    pieces.Delimiter := BRIEF_PART_SEP;
    pieces.StrictDelimiter := True;
    badSource := 0;
    badOrder := 0;
    badDup := 0;
    for i := 0 to High(FCore.Docs) do
      begin
        pieces.DelimitedText := FCore.Docs[i].Parts;
        lastPos := 1;
        for j := 0 to pieces.Count - 1 do
          begin
            at := Pos(pieces[j], FCore.Docs[i].Text_, lastPos);
            if at = 0 then
                Inc(badSource);
            if (at > 0) and (at <= lastPos) and (j > 0) then
                Inc(badOrder);
            if at > 0 then
                lastPos := at;
            { The same sentence twice in a five sentence brief wastes a fifth of
              the space, so it counts as a defect. }
            if DupBefore_(pieces, j) then
                Inc(badDup);
          end;
        if pieces.Count <> FCore.Docs[i].Picked then
            Inc(badSource);
      end;
    Checks.Check('summary-from-source', badSource = 0,
      Format('sentences_not_found_in_source=%d', [badSource]));
    Checks.Check('summary-order', badOrder = 0,
      Format('out_of_order_sentences=%d', [badOrder]));
    Checks.Check('summary-no-duplicate', badDup = 0,
      Format('duplicate_sentences=%d', [badDup]));

    badCompress := 0;
    for i := 0 to High(FCore.Docs) do
        if FCore.Docs[i].Compress >= 100 then
            Inc(badCompress);
    { A document of four long sentences cannot lose much: picking two of them is
      already a half.  The ceiling that matters is "the brief is shorter than the
      document", plus an average that shows the batch really was compressed. }
    Checks.Check('compress-sane', (badCompress = 0) and (FCore.AvgCompress <= 45),
      Format('docs_not_compressed=%d avg=%.1f%% (limit 45%%)', [badCompress,
       FCore.AvgCompress]));

    mathOK := FCore.TotalChars > 0;
    if mathOK then
        mathOK := Abs(FCore.AvgCompress - FCore.TotalSummaryChars * 100 / FCore.TotalChars) < 0.05;
    Checks.Check('batch-math', mathOK, Format('avg=%.2f total_chars=%d summary_chars=%d',
      [FCore.AvgCompress, FCore.TotalChars, FCore.TotalSummaryChars]));

    { A term that is a keyword of exactly one document is not a trend; the
      cross-document table is supposed to surface repeats. }
    lines := TStringList.Create;
    names.Delimiter := #9;
    names.StrictDelimiter := True;
    topRows := FCore.TopKeywords(10, lines);
    bad := 0;
    for i := 0 to lines.Count - 1 do
      begin
        names.DelimitedText := lines[i];
        if names.Count < 2 then
            Inc(bad)
        else if StrToInt64Def(names[1], 0) < 2 then
            Inc(bad);
      end;
    firstTerm := 'none';
    if lines.Count > 0 then
        firstTerm := lines[0];
    Checks.Check('top-keywords-repeat', (topRows = 10) and (bad = 0),
      Format('rows=%d with_single_document=%d first=%s', [topRows, bad, firstTerm]));
    FreeAndNil(lines);

    RunExport;
    csv := FLastCsv;
    if FileExists(csv) then
      begin
        lines := TStringList.Create;
        try
          lines.LoadFromFile(csv);
          Checks.Check('csv-written', lines.Count = Length(FCore.Docs) + 1,
            Format('file=%s lines=%d expected=%d', [ExtractFileName(csv), lines.Count,
             Length(FCore.Docs) + 1]));
        finally
          FreeAndNil(lines);
        end;
      end
    else
        Checks.Check('csv-written', False, 'file missing: ' + ExtractFileName(csv));

    { Roughly 12k characters a second on one core: enough for a batch to feel like
      a button, not enough to hide behind a smaller bound.  The gate is 12 s and
      the measured number is printed, so a regression stays visible. }
    speedOK := FCore.Ms <= 12000;
    Checks.Check('brief-speed', speedOK,
      Format('docs=%d ms=%d chars=%d chars_per_sec=%d',
       [Length(FCore.Docs), FCore.Ms, FCore.TotalChars,
        (FCore.TotalChars * 1000) div (FCore.Ms + 1)]));

    FSummaryLabel.Caption := FSummaryLabel.Caption + '  |  自检：通过 ' +
      IntToStr(Checks.PassCount) + ' 项，失败 ' + IntToStr(Checks.FailCount) + ' 项';
    SetStatus(Format('自检完成：通过 %d 项，失败 %d 项',
      [Checks.PassCount, Checks.FailCount]));

    FReport := Checks.Report;
    Result := Checks.FailCount;
  finally
    names.Free;
    pieces.Free;
    Checks.Free;
  end;
end;

procedure TBriefForm.Execute;
var
  ReportFile, UiFile, PreviewFile, ShotFile, ShotArg: string;
  FailCount, Clicked, I2: Integer;
  Lines: TStringList;
begin
  if HasArg('--clicks') then
    begin
      Show;
      Application.ProcessMessages;
      Clicked := 0;
      FLoadButton.Click;
      Inc(Clicked);
      FBriefButton.Click;
      Inc(Clicked);
      FKeysButton.Click;
      Inc(Clicked);
      FExportButton.Click;
      Inc(Clicked);
      FRunAllButton.Click;
      Inc(Clicked);
      Application.ProcessMessages;
      Sleep(200);
      ShotFile := ExeSideFile('clicks.png');
      SaveFormPng(Self, ShotFile);
      Lines := TStringList.Create;
      try
        Lines.Add('CLICKS=' + IntToStr(Clicked));
        Lines.Add('GRID_ROWS=' + IntToStr(FGrid.RowCount - 1));
        Lines.Add('SUMMARY=' + FSummaryLabel.Caption);
        Lines.Add('STATUS=' + FStatusLabel.Caption);
        Lines.Add('CSV=' + ExtractFileName(FLastCsv));
        Lines.Add('shot=' + ExtractFileName(ShotFile));
        Lines.Add('--- grid row 1 ---');
        if FGrid.RowCount > 1 then
            Lines.Add(FGrid.Cells[ColIndex, 1] + ' | ' + FGrid.Cells[ColOrigin, 1] + ' | ' +
              FGrid.Cells[ColChars, 1] + ' | ' + FGrid.Cells[ColPicked, 1] + ' | ' +
              FGrid.Cells[ColCompress, 1] + ' | ' + FGrid.Cells[ColKeywords, 1]);
        Lines.Add('--- detail ---');
        for I2 := 0 to FDetailMemo.Lines.Count - 1 do
            Lines.Add(FDetailMemo.Lines[I2]);
        SaveUtf8Text(ExeSideFile('clicks.txt'), Lines.Text);
      finally
        Lines.Free;
      end;
      Halt(0);
    end;

  if HasArg('--selftest') then
    begin
      ReportFile := ExeSideFile('selftest.txt');
      UiFile := ExeSideFile('screen.png');
      PreviewFile := ExeSideFile('preview.png');
      { A selftest that dies must still leave a report behind: without this the
        process vanishes, Halt never runs and there is no evidence of what broke. }
      try
        FailCount := RunSelfTest;
      except
        on E: Exception do
          begin
            FailCount := 1;
            FReport := 'selftest-crash=FAIL ' + E.ClassName + ': ' + E.Message;
          end;
      end;

      Show;
      Application.ProcessMessages;
      Sleep(200);
      if not SaveGridShot(PreviewFile) then
          Inc(FailCount);
      if not SaveFormPng(Self, UiFile) then
          Inc(FailCount);

      Lines := TStringList.Create;
      try
        Lines.Text := FReport;
        Lines.Add('docs=' + IntToStr(Length(FCore.Docs)));
        Lines.Add('chars=' + IntToStr(FCore.TotalChars) + ' summary_chars=' +
          IntToStr(FCore.TotalSummaryChars) + ' compress=' +
          Format('%.2f%%', [FCore.AvgCompress]));
        Lines.Add('keyword_terms=' + IntToStr(FCore.KeywordCount) + ' ms=' + IntToStr(FCore.Ms));
        Lines.Add('csv=' + ExtractFileName(FLastCsv));
        Lines.Add('summary=' + FSummaryLabel.Caption);
        Lines.Add('ui=' + ExtractFileName(UiFile));
        Lines.Add('preview=' + ExtractFileName(PreviewFile));
        Lines.Add('exe=' + ExtractFileName(ParamStr(0)));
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

  ShotArg := ArgValue('--shot=');
  if (ShotArg <> '') or HasArg('--shot') then
    begin
      RunLoad;
      RunBrief;
      if ShotArg = '' then
          ShotArg := ExeSideFile('screen.png');
      CaptureShot(ShotArg);
    end;

  { Show first, then work: a window that only appears after the first briefing
    pass looks frozen. }
  Show;
  Application.ProcessMessages;
  SetStatus('正在载入长文与首次简报…');
  RunLoad;
  RunBrief;
  Application.Run;
end;

end.
