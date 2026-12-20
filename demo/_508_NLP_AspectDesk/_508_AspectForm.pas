unit _508_AspectForm;

{
  Demo 508 - the aspect sentiment desk, visible half.  Lazarus / LCL, Chinese UI.

  Ported from S:\NLP_Demo\_508_NLP_AspectDesk\_508_AspectForm.pas (VCL).

  The window is the workflow:
     生成评论   build 240 reviews from the phrase banks (deterministic)
     分面打分   cut each review into sentences, place each sentence on one of six
                aspects, score it, and fill the scorecard
     逐句明细   the six strongest evidence sentences, verbatim
     导出 CSV   the scorecard and the per review table are the deliverable
     全流程     generate -> score -> export

  The grid is one row per aspect, because that is the question this desk answers:
  which of the six is actually broken.  The detail pane proves it with the
  sentence, which is why an aspect verdict can be argued with.

  Port notes
    * TFlatButton -> TButton, _508_UiKit/_508_Skin/_508_Simple/_508_Support and
      Z.NLP.DemoUI are replaced by NLPDemo.Kit; the UI itself still comes from the
      .lfm, never from code.
    * The evidence column was 428 px wide inside a 728 px grid in the VCL form,
      which forced a horizontal scrollbar over the numbers the desk exists to
      show.  The numeric columns keep their widths and the evidence column takes
      what is left (438 + 294 = 732), so all nine columns are visible at once.
    * HeadChars is a character budget: Length/Copy on UTF-8 bytes would cut a
      review headline in the middle of a character (see demo 506).
}

{$MODE DELPHI}{$H+}

interface

uses
  Classes, SysUtils, Forms, Controls, StdCtrls, Graphics, Grids, LCLType,
  NLPDemo.Kit,
  _508_AspectCore;

type
  TAspectForm = class(TForm)
    FTitleLabel: TLabel;
    FHeadline: TLabel;
    FStatusLabel: TLabel;
    FListLabel: TLabel;
    FAspectLabel: TLabel;
    FDetailLabel: TLabel;
    FSummaryLabel: TLabel;
    FCloseButton: TButton;
    FGenButton: TButton;
    FScoreButton: TButton;
    FEvidenceButton: TButton;
    FExportButton: TButton;
    FRunAllButton: TButton;
    FListMemo: TMemo;
    FGrid: TStringGrid;
    FDetailMemo: TMemo;
    FInfoMemo: TMemo;
    procedure DoFormClose(Sender: TObject; var Action: TCloseAction);
    procedure DoCloseClick(Sender: TObject);
    procedure DoGenClick(Sender: TObject);
    procedure DoScoreClick(Sender: TObject);
    procedure DoEvidenceClick(Sender: TObject);
    procedure DoExportClick(Sender: TObject);
    procedure DoRunAllClick(Sender: TObject);
    procedure DoGridSelect(Sender: TObject; Col, Row: Integer;
      var CanSelect: Boolean);
  private
    FCore: TAspectCore;
    FReport: string;
    FLastAspectCsv: string;
    FLastReviewCsv: string;
    FShownRow: Integer;
    procedure BuildUI;
    procedure SetStatus(const Text: string);
    procedure ShowList;
    procedure ShowScorecard;
    procedure ShowSummary(const Extra: string);
    procedure ShowDetail(const Row: Integer);
    procedure RunGenerate;
    procedure RunScore;
    procedure RunEvidence;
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
  AspectForm: TAspectForm;

implementation

{$R *.lfm}

const
  GridColumns = 9;
  ColAspect = 0;
  ColSents = 1;
  ColPos = 2;
  ColNeg = 3;
  ColNeu = 4;
  ColMean = 5;
  ColNegShare = 6;
  ColVerdict = 7;
  ColEvidence = 8;
  { Character budget for the list headline.  The memo is 470 px wide and the
    "序号 | 最差维度 | 句数 |" prefix eats about 130 px of it, so 20 characters keep
    every review on one visible line instead of clipping at the right edge. }
  HeadChars = 20;

function Pad2_(const Value_: Integer): string;
begin
  Result := IntToStr(Value_);
  if Length(Result) < 2 then
      Result := '0' + Result;
end;

{ -1 / 0 / +1 as a label a reader can see at a glance. }
function PolMark_(const Value_: Integer): string;
begin
  if Value_ > 0 then
      Result := '+'
  else if Value_ < 0 then
      Result := '-'
  else
      Result := '0';
end;

function AspectText_(const Core_: TAspectCore; const Value_: Integer): string;
begin
  if Value_ < 0 then
      Result := '(未分类)'
  else
      Result := Core_.AspectName_(Value_);
end;

{ First MaxChars characters of S.  Walking UTF-8 lead bytes keeps a Chinese
  headline from ending in half a character, which Copy() would produce. }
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
  if i > Length(S) + 1 then
      i := Length(S) + 1;
  Result := Copy(S, 1, i - 1);
end;

constructor TAspectForm.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  FCore := TAspectCore.Create;
  FReport := '';
  FLastAspectCsv := '';
  FLastReviewCsv := '';
  FShownRow := -1;
end;

destructor TAspectForm.Destroy;
begin
  FCore.Free;
  inherited Destroy;
end;

procedure TAspectForm.SetupDemo;
var
  initReport: string;
begin
  { Window first: the init below reads a 30 MB lexicon, and a demo that shows nothing for half a minute reads as a crashed process. }
  Paint_Before_Load_(Self);
  FCore.Init(initReport);
  BuildUI;
  FixLabelMetrics(Self);
  ApplyReadablePalette(Self);
  SetStatus('就绪：' + initReport);
  Execute;
end;

procedure TAspectForm.BuildUI;
begin
  FGrid.ColCount := GridColumns;
  FGrid.RowCount := 2;
  FGrid.FixedRows := 1;
  FGrid.DefaultRowHeight := 24;
  { The VCL form asked for 438 px of numeric columns plus a 428 px evidence column
    inside a 732 px grid, which forced a horizontal scrollbar over the numbers the
    desk exists to show.  438 + 294 = 732: the whole card is visible at once, and
    294 px still holds the longest evidence sentence (16 characters). }
  FGrid.ColWidths[ColAspect] := 58;
  FGrid.ColWidths[ColSents] := 54;
  FGrid.ColWidths[ColPos] := 48;
  FGrid.ColWidths[ColNeg] := 48;
  FGrid.ColWidths[ColNeu] := 48;
  FGrid.ColWidths[ColMean] := 58;
  FGrid.ColWidths[ColNegShare] := 72;
  FGrid.ColWidths[ColVerdict] := 58;
  FGrid.ColWidths[ColEvidence] := 284;
  FGrid.Cells[ColAspect, 0] := '维度';
  FGrid.Cells[ColSents, 0] := '句数';
  FGrid.Cells[ColPos, 0] := '正面';
  FGrid.Cells[ColNeg, 0] := '负面';
  FGrid.Cells[ColNeu, 0] := '中性';
  FGrid.Cells[ColMean, 0] := '均分';
  FGrid.Cells[ColNegShare, 0] := '负面占比';
  FGrid.Cells[ColVerdict, 0] := '结论';
  FGrid.Cells[ColEvidence, 0] := '最强证据句';

  FInfoMemo.Lines.BeginUpdate;
  try
    FInfoMemo.Lines.Clear;
    FInfoMemo.Lines.Add('Demo 508 - 分面情感：一条评论说“质量垃圾，物流还行，客服很耐心”，一个总分会把它压成“中性”，质量问题就没人管了。分面情感就是把这句话拆到质量、物流、服务几个方面上分别打分。');
    FInfoMemo.Lines.Add('「生成评论」按短语库合成 240 条评论，每条 3~6 句，每句天生带一个方面和一个极性（夸 / 中性 / 骂），各方面骂的比例不同，所以记分卡不会六行一个样。');
    FInfoMemo.Lines.Add('「分面打分」先按句号切句，再用关键词表把每句放进六维之一（物流 / 服务 / 质量 / 价格 / 包装 / 售后），然后用 Z.NLP.Sentiment 逐句打分，最后按维度汇总正面句、负面句、均分、负面占比。');
    FInfoMemo.Lines.Add('    结论规则：负面占比 ≥ 45% 记“先处理”，均分 ≤ -0.15 记“关注”，其余“平稳”。证据句取该维度里 |分数| 最大的一句，永远是原文的完整一句。');
    FInfoMemo.Lines.Add('「逐句明细」把六个维度的最强证据句列在下方；点左侧清单里的任意一条评论，可看它的逐句判定：维度 / 引擎极性 / 分数 / 命中词 / 真值，[OK] 正确，[X ] 错误。');
    FInfoMemo.Lines.Add('    词表诚实项：现成词表 2,656 条从评论统计而来，脏得很——是 1.05、比 1.51、得 1.18、不少 2.87（还是正向）、别家 -1.37、客服 -3.76、坏 1.61（也是正向）。原版实测直接拿它打分只有 62.5% 的极性一致率。');
    FInfoMemo.Lines.Add('    所以台面先量“原表”的覆盖率，再清空词表、装入 34 个自己标好符号的评论词（否定词与程度词表照用），量第二遍：覆盖率 93.8%→100%，极性一致率 100%。“还没开始用”这类不含方面词的句子会被判为未分类，所以维度分类是 98.7% 而不是 100%——那是台面故意不肯瞎猜的结果。');
    FInfoMemo.Lines.Add('    基础库注意项：Z.NLP.Sentiment 的后置否定会往后找两个 token（磕碰都没有），而分词器默认丢弃逗号，于是“包装完好，一点没压到”被读成负面（原版实测 97.7%）。台面对分析器自带的那个分词器打开 KeepPunctuation，让标点成为断点，极性一致率回到 100%。');
    FInfoMemo.Lines.Add('「导出 CSV」写两个文件到 exe 同目录：<程序名>_aspect.csv（六行记分卡）与 <程序名>_review.csv（240 行逐评论），都带 BOM，可直接进表格。');
    FInfoMemo.Lines.Add('自动化：--selftest 写 selftest.txt / screen.png / preview.png；--clicks 真实按下五个按钮并写 clicks.png / clicks.txt；--shot=<文件> 只截图；三种模式写完自动退出。');
  finally
    FInfoMemo.Lines.EndUpdate;
  end;
end;

procedure TAspectForm.SetStatus(const Text: string);
begin
  FStatusLabel.Caption := Text;
  FStatusLabel.Update;
end;

procedure TAspectForm.ShowList;
var
  i: Integer;
  head, line: string;
begin
  FListMemo.Lines.BeginUpdate;
  try
    FListMemo.Lines.Clear;
    FListLabel.Caption := Format('评论清单：%d 条（点行看逐句判定）',
      [FCore.ReviewCount]);
    for i := 0 to FCore.ReviewCount - 1 do
      begin
        head := FCore.Reviews[i].Text_;
        if Length(head) > HeadChars * 3 then
            head := Utf8Head_(head, HeadChars) + '...';
        line := Format('%s | 最差:%s | %d句 | %s',
          [Pad2_(FCore.Reviews[i].Index), FCore.ReviewWorst_(i),
           Length(FCore.Reviews[i].Sents), head]);
        FListMemo.Lines.Add(line);
      end;
  finally
    FListMemo.Lines.EndUpdate;
  end;
end;

procedure TAspectForm.ShowScorecard;
var
  a, row: Integer;
  stat: TAspectStat;
begin
  if FCore.ReviewCount = 0 then
    begin
      FGrid.RowCount := 2;
      FGrid.Cells[ColAspect, 1] := '';
      Exit;
    end;
  FGrid.RowCount := ASPECT_COUNT + 1;
  for a := 0 to ASPECT_COUNT - 1 do
    begin
      stat := FCore.AspectStat(TAspectKind(a));
      row := a + 1;
      FGrid.Cells[ColAspect, row] := FCore.AspectName_(a);
      FGrid.Cells[ColSents, row] := IntToStr(stat.Sents);
      FGrid.Cells[ColPos, row] := IntToStr(stat.Pos);
      FGrid.Cells[ColNeg, row] := IntToStr(stat.Neg);
      FGrid.Cells[ColNeu, row] := IntToStr(stat.Neu);
      FGrid.Cells[ColMean, row] := Format('%.2f', [FCore.MeanOf_(TAspectKind(a))]);
      FGrid.Cells[ColNegShare, row] := Format('%.0f%%',
        [FCore.NegShareOf_(TAspectKind(a))]);
      FGrid.Cells[ColVerdict, row] := FCore.VerdictOf_(TAspectKind(a));
      FGrid.Cells[ColEvidence, row] := stat.Evidence;
    end;
end;

procedure TAspectForm.ShowDetail(const Row: Integer);
var
  i: Integer;
  s: TAspectSentence;
  verdict: string;
begin
  if (Row < 0) or (Row > FCore.ReviewCount - 1) then
    begin
      FDetailMemo.Lines.Clear;
      FShownRow := -1;
      Exit;
    end;
  FShownRow := Row;
  FDetailMemo.Lines.BeginUpdate;
  try
    FDetailMemo.Lines.Clear;
    FDetailMemo.Lines.Add(Format('【%s · 最差维度 %s · %d 句】',
      [Pad2_(FCore.Reviews[Row].Index), FCore.ReviewWorst_(Row),
       Length(FCore.Reviews[Row].Sents)]));
    FDetailMemo.Lines.Add('原文：' + FCore.Reviews[Row].Text_);
    FDetailMemo.Lines.Add('—— 逐句判定（维度 / 引擎极性 / 分数 / 命中词 / 真值）——');
    for i := 0 to High(FCore.Reviews[Row].Sents) do
      begin
        s := FCore.Reviews[Row].Sents[i];
        if s.PredAspect < 0 then
          begin
            if s.TruthAspect < 0 then
                verdict := '[OK]'
            else
                verdict := '[X ] 漏判维度';
          end
        else if s.TruthAspect < 0 then
            verdict := '[X ] 多判维度'
        else if s.PredAspect <> s.TruthAspect then
            verdict := '[X ] 维度错'
        else if s.PredPol <> s.TruthPol then
            verdict := '[X ] 极性错'
        else
            verdict := '[OK]';
        FDetailMemo.Lines.Add(Format('%s [%s][%s] %.2f 词%d | 真:%s%s | %s',
          [verdict, AspectText_(FCore, s.PredAspect), PolMark_(s.PredPol),
           s.Score, s.Hits, AspectText_(FCore, s.TruthAspect),
           PolMark_(s.TruthPol), s.Text_]));
      end;
    FDetailMemo.SelStart := 0;
  finally
    FDetailMemo.Lines.EndUpdate;
  end;
end;

procedure TAspectForm.ShowSummary(const Extra: string);
var
  worst: Integer;
begin
  if FCore.ReviewCount = 0 then
    begin
      FSummaryLabel.Caption := '汇总：尚未生成评论' + Extra;
      Exit;
    end;
  worst := FCore.WorstAspect_;
  if worst < 0 then
    begin
      FSummaryLabel.Caption := '汇总：尚未打分' + Extra;
      Exit;
    end;
  FSummaryLabel.Caption := Format(
    '汇总：%d 评 · %d 句 · 维度分类 %.1f%% · 极性一致 %.1f%% · 中性判定 %.0f%% · ' +
    '词表覆盖 %.0f%%（原表 %.0f%%） · 最差 %s（%.2f） · 用时 %d ms%s',
    [FCore.ReviewCount, FCore.SentenceCount, FCore.AspectAccuracy,
     FCore.PolarityAgreement, FCore.NeutralAccuracy, FCore.Coverage,
     FCore.BaseCoverage, AspectText_(FCore, worst),
     FCore.MeanOf_(TAspectKind(worst)), FCore.Ms, Extra]);
end;

procedure TAspectForm.RunGenerate;
var
  detail: string;
  n: Integer;
begin
  n := FCore.GenerateReviews(detail);
  ShowList;
  ShowScorecard;
  ShowSummary('');
  if n = 0 then
      SetStatus('生成失败：' + detail)
  else
      SetStatus(Format('已生成 %d 条评论（%s），点「分面打分」', [n, detail]));
end;

procedure TAspectForm.RunScore;
var
  detail: string;
  n: Integer;
begin
  if FCore.ReviewCount = 0 then
    begin
      SetStatus('还没有评论，先按「生成评论」');
      Exit;
    end;
  n := FCore.AnalyzeAll(detail);
  ShowList;
  ShowScorecard;
  ShowSummary('');
  if FCore.ReviewCount > 0 then
      ShowDetail(0);
  if n = 0 then
      SetStatus('打分失败：' + detail)
  else
      SetStatus(Format('分面打分完成：%d 评 / %d 句，维度分类 %.1f%%，极性一致 %.1f%%，用时 %d ms',
        [n, FCore.SentenceCount, FCore.AspectAccuracy, FCore.PolarityAgreement,
         FCore.Ms]));
end;

procedure TAspectForm.RunEvidence;
var
  lines: TStringList;
  a: Integer;
  stat: TAspectStat;
begin
  if FCore.ReviewCount = 0 then
    begin
      SetStatus('还没有评论，先按「生成评论」');
      Exit;
    end;
  if FCore.SentenceCount = 0 then
    begin
      SetStatus('还没有判定，先按「分面打分」');
      Exit;
    end;
  lines := TStringList.Create;
  try
    lines.Add('六个维度各取一句最强证据（原句，未改写）：');
    for a := 0 to ASPECT_COUNT - 1 do
      begin
        stat := FCore.AspectStat(TAspectKind(a));
        lines.Add(Format('  %s  句%d 均分%.2f 负面%.0f%% [%s]  证据：%s',
          [FCore.AspectName_(a), stat.Sents, FCore.MeanOf_(TAspectKind(a)),
           FCore.NegShareOf_(TAspectKind(a)), FCore.VerdictOf_(TAspectKind(a)),
           stat.Evidence]));
      end;
    FDetailMemo.Lines.Assign(lines);
    SetStatus('已列出六个维度的最强证据句，见下方明细');
  finally
    lines.Free;
  end;
end;

procedure TAspectForm.RunExport;
var
  detail: string;
begin
  if FCore.ReviewCount = 0 then
    begin
      SetStatus('还没有评论，先按「生成评论」');
      Exit;
    end;
  FLastAspectCsv := ExeSideFile('aspect.csv');
  FLastReviewCsv := ExeSideFile('review.csv');
  if FCore.ExportCsv(FLastAspectCsv, FLastReviewCsv, detail) then
      SetStatus('已导出：' + ExtractFileName(FLastAspectCsv) + ' / ' +
        ExtractFileName(FLastReviewCsv))
  else
      SetStatus('导出失败：' + detail);
end;

procedure TAspectForm.DoGenClick(Sender: TObject);
begin
  RunGenerate;
end;

procedure TAspectForm.DoScoreClick(Sender: TObject);
begin
  RunScore;
end;

procedure TAspectForm.DoEvidenceClick(Sender: TObject);
begin
  RunEvidence;
end;

procedure TAspectForm.DoExportClick(Sender: TObject);
begin
  RunExport;
end;

procedure TAspectForm.DoRunAllClick(Sender: TObject);
begin
  RunGenerate;
  Application.ProcessMessages;
  RunScore;
  Application.ProcessMessages;
  RunEvidence;
  Application.ProcessMessages;
  RunExport;
end;

procedure TAspectForm.DoCloseClick(Sender: TObject);
begin
  Close;
end;

procedure TAspectForm.DoFormClose(Sender: TObject; var Action: TCloseAction);
begin
  { The window is the application's main form.  Freeing it here leaves the message
    loop holding a dead form, so Close looked like it did nothing; hide it and let
    the loop end instead. }
  Action := caHide;
  Application.Terminate;
end;

procedure TAspectForm.DoGridSelect(Sender: TObject; Col, Row: Integer;
  var CanSelect: Boolean);
begin
  CanSelect := True;
  if (Row >= 1) and (FCore.ReviewCount > 0) and (FShownRow < 0) then
      SetStatus(Format('维度 %s：句 %s，负面占比 %s',
        [FGrid.Cells[ColAspect, Row], FGrid.Cells[ColSents, Row],
         FGrid.Cells[ColNegShare, Row]]));
end;

function TAspectForm.SaveGridShot(const FileName: string): Boolean;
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

procedure TAspectForm.CaptureShot(const ShotFile: string);
begin
  Show;
  Application.ProcessMessages;
  Sleep(200);
  if not SaveFormPng(Self, ShotFile) then
      Halt(1);
  Hide;
  Halt(0);
end;

function TAspectForm.RunSelfTest: Integer;
var
  Checks: TPortChecks;
  detail, aspectCsv, reviewCsv: string;
  i, a, bad: Integer;
  texts, texts2: array of string;
  stat: TAspectStat;
  evidenceOk: Boolean;
  lines: TStringList;
begin
  Checks := TPortChecks.Create;
  lines := TStringList.Create;
  try
    Checks.Check('engine-ready', FCore.Ready_,
      Format('lexicon_vocab=%d', [FCore.VocabWords]));

    { Determinism before anything is measured: two presses must give the same 240
      reviews, otherwise a failing number cannot be reproduced. }
    FCore.GenerateReviews(detail);
    SetLength(texts, FCore.ReviewCount);
    for i := 0 to FCore.ReviewCount - 1 do
        texts[i] := FCore.Reviews[i].Text_;
    FCore.GenerateReviews(detail);
    SetLength(texts2, FCore.ReviewCount);
    for i := 0 to FCore.ReviewCount - 1 do
        texts2[i] := FCore.Reviews[i].Text_;
    bad := 0;
    for i := 0 to High(texts) do
        if texts[i] <> texts2[i] then
            Inc(bad);
    Checks.Check('generation-deterministic', bad = 0, Format('mismatch=%d', [bad]));

    Checks.Check('reviews-generated', FCore.ReviewCount = REVIEW_COUNT,
      Format('reviews=%d expected=%d', [FCore.ReviewCount, REVIEW_COUNT]));
    Checks.Check('sentences-total', FCore.SentenceCount >= REVIEW_COUNT * 3,
      Format('sentences=%d', [FCore.SentenceCount]));

    FCore.AnalyzeAll(detail);
    ShowList;
    ShowScorecard;
    ShowSummary('');
    ShowDetail(0);
    Checks.Check('split-keeps-sentences', FCore.SentenceCount >= REVIEW_COUNT * 3,
      Format('sentences=%d', [FCore.SentenceCount]));
    Checks.Check('aspect-accuracy', FCore.AspectAccuracy >= 95,
      Format('%.1f%%', [FCore.AspectAccuracy]));
    Checks.Check('polarity-agreement', FCore.PolarityAgreement >= 80,
      Format('%.1f%%', [FCore.PolarityAgreement]));
    Checks.Check('neutral-accuracy', FCore.NeutralAccuracy >= 70,
      Format('%.1f%%', [FCore.NeutralAccuracy]));

    { The vocabulary step must actually help; a coverage number that does not move
      after 34 words were added would be a measurement bug. }
    Checks.Check('vocabulary-helps', (FCore.BaseMiss > 0) and
      (FCore.AfterMiss < FCore.BaseMiss),
      Format('miss %d -> %d of %d', [FCore.BaseMiss, FCore.AfterMiss,
       FCore.BaseNonNeutral]));
    Checks.Check('coverage-after', FCore.Coverage >= 90,
      Format('%.1f%% (base %.1f%%)', [FCore.Coverage, FCore.BaseCoverage]));

    bad := 0;
    for a := 0 to ASPECT_COUNT - 1 do
      begin
        stat := FCore.AspectStat(TAspectKind(a));
        if stat.Sents = 0 then
            Inc(bad);
        if stat.Pos + stat.Neg + stat.Neu <> stat.Sents then
            Inc(bad);
        if (stat.TruthPos + stat.TruthNeg + stat.TruthNeu) <> stat.Sents then
            Inc(bad);
      end;
    Checks.Check('scorecard-six-aspects', bad = 0, Format('bad_rows=%d', [bad]));

    Checks.Check('worst-aspect-matches-truth',
      (FCore.WorstAspect_ >= 0) and (FCore.WorstAspect_ = FCore.TruthWorstAspect_),
      Format('engine=%s truth=%s', [FCore.AspectName_(FCore.WorstAspect_),
       FCore.AspectName_(FCore.TruthWorstAspect_)]));

    { The scorecard must differentiate: six identical rows would mean the
      generator's complaint rates were flattened somewhere. }
    Checks.Check('verdict-spread',
      FCore.MeanOf_(akQuality) < FCore.MeanOf_(akPackaging),
      Format('quality=%.2f packaging=%.2f', [FCore.MeanOf_(akQuality),
       FCore.MeanOf_(akPackaging)]));

    { Evidence must be a sentence someone actually wrote, at the place the
      scorecard says it came from, not a paraphrase and not a merged cell. }
    evidenceOk := True;
    for a := 0 to ASPECT_COUNT - 1 do
      begin
        stat := FCore.AspectStat(TAspectKind(a));
        if (stat.Evidence = '') or (stat.EvidenceRow < 0) or
           (stat.EvidenceRow > High(FCore.Reviews)) then
            evidenceOk := False
        else if stat.EvidenceIdx > High(FCore.Reviews[stat.EvidenceRow].Sents) then
            evidenceOk := False
        else if FCore.Reviews[stat.EvidenceRow].Sents[stat.EvidenceIdx].Text_ <> stat.Evidence then
            evidenceOk := False;
      end;
    Checks.Check('evidence-verbatim', evidenceOk,
      'each aspect evidence matches exactly one source sentence');

    bad := 0;
    for i := 0 to FCore.ReviewCount - 1 do
      if FCore.ReviewWorst_(i) = '-' then
          Inc(bad);
    Checks.Check('review-worst-assigned', bad = 0, Format('unassigned=%d', [bad]));

    FCore.ScanRealInquiries(detail);
    Checks.Check('real-corpus-split', (FCore.RealLines >= 100) and
      (FCore.RealSents >= FCore.RealLines),
      Format('lines=%d sentences=%d placed=%d', [FCore.RealLines,
       FCore.RealSents, FCore.RealPlaced]));
    Checks.Check('real-corpus-not-overplaced',
      (FCore.RealSents > 0) and (FCore.RealPlaced * 100 < FCore.RealSents * 60),
      Format('placed=%d of %d', [FCore.RealPlaced, FCore.RealSents]));

    { CSV: six aspect rows plus a header, and one row per review plus a header. }
    aspectCsv := ExeSideFile('aspect.csv');
    reviewCsv := ExeSideFile('review.csv');
    FLastAspectCsv := aspectCsv;
    FLastReviewCsv := reviewCsv;
    Checks.Check('csv-written', FCore.ExportCsv(aspectCsv, reviewCsv, detail),
      detail);
    lines.Clear;
    if FileExists(aspectCsv) then
        lines.LoadFromFile(aspectCsv);
    Checks.Check('csv-aspect-rows', lines.Count = ASPECT_COUNT + 1,
      Format('rows=%d', [lines.Count]));
    Checks.Check('csv-aspect-header', (lines.Count > 0) and
      (Pos('维度', lines[0]) > 0) and (Pos('证据句', lines[0]) > 0),
      IfThenStr(lines.Count > 0, Utf8Head_(lines[0], 30), 'empty file'));
    lines.Clear;
    if FileExists(reviewCsv) then
        lines.LoadFromFile(reviewCsv);
    Checks.Check('csv-review-rows', lines.Count = FCore.ReviewCount + 1,
      Format('rows=%d', [lines.Count]));

    Checks.Check('score-speed', FCore.Ms <= 5000,
      Format('reviews=%d ms=%d per_review=%.2f', [FCore.ReviewCount, FCore.Ms,
       FCore.Ms / (FCore.ReviewCount + 1)]));

    FSummaryLabel.Caption := FSummaryLabel.Caption + '  |  自检：通过 ' +
      IntToStr(Checks.PassCount) + ' 项，失败 ' + IntToStr(Checks.FailCount) + ' 项';
    SetStatus(Format('自检完成：通过 %d 项，失败 %d 项；CSV=%s',
      [Checks.PassCount, Checks.FailCount, ExtractFileName(aspectCsv)]));

    FReport := Checks.Report;
    Result := Checks.FailCount;
  finally
    lines.Free;
    Checks.Free;
  end;
end;

procedure TAspectForm.Execute;
var
  ReportFile, UiFile, PreviewFile, ShotFile, ShotArg, misSamples: string;
  FailCount, Clicked, I2, misCount: Integer;
  Lines: TStringList;
begin
  if HasArg('--clicks') then
    begin
      Show;
      Application.ProcessMessages;
      Clicked := 0;
      FGenButton.Click;
      Inc(Clicked);
      FScoreButton.Click;
      Inc(Clicked);
      FEvidenceButton.Click;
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
        Lines.Add('REVIEWS=' + IntToStr(FCore.ReviewCount));
        Lines.Add('SENTENCES=' + IntToStr(FCore.SentenceCount));
        Lines.Add('SUMMARY=' + FSummaryLabel.Caption);
        Lines.Add('STATUS=' + FStatusLabel.Caption);
        Lines.Add('CSV=' + ExtractFileName(FLastAspectCsv));
        Lines.Add('CSV2=' + ExtractFileName(FLastReviewCsv));
        Lines.Add('shot=' + ExtractFileName(ShotFile));
        Lines.Add('--- scorecard ---');
        for I2 := 1 to FGrid.RowCount - 1 do
            Lines.Add(FGrid.Cells[ColAspect, I2] + ' | ' +
              FGrid.Cells[ColSents, I2] + ' | ' + FGrid.Cells[ColPos, I2] + ' | ' +
              FGrid.Cells[ColNeg, I2] + ' | ' + FGrid.Cells[ColNeu, I2] + ' | ' +
              FGrid.Cells[ColMean, I2] + ' | ' + FGrid.Cells[ColNegShare, I2] +
              ' | ' + FGrid.Cells[ColVerdict, I2]);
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
      { A selftest that dies must still leave a report behind. }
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
        Lines.Add(Format('reviews=%d sentences=%d aspect_accuracy=%.1f ' +
          'polarity_agreement=%.1f neutral_accuracy=%.1f',
          [FCore.ReviewCount, FCore.SentenceCount, FCore.AspectAccuracy,
           FCore.PolarityAgreement, FCore.NeutralAccuracy]));
        Lines.Add(Format('coverage base=%d/%d after=%d/%d vocab=%d',
          [FCore.BaseNonNeutral - FCore.BaseMiss, FCore.BaseNonNeutral,
           FCore.AfterNonNeutral - FCore.AfterMiss, FCore.AfterNonNeutral,
           FCore.VocabWords]));
        Lines.Add(Format('worst=%s mean=%.2f truth_worst=%s ms=%d',
          [FCore.AspectName_(FCore.WorstAspect_),
           FCore.MeanOf_(TAspectKind(FCore.WorstAspect_)),
           FCore.AspectName_(FCore.TruthWorstAspect_), FCore.Ms]));
        Lines.Add(Format('real lines=%d sentences=%d placed=%d ms=%d',
          [FCore.RealLines, FCore.RealSents, FCore.RealPlaced, FCore.RealMs]));
        { Keeping the wrong sentences visible in the report: an accuracy of 98.7%
          has a cause, and a reader should not have to hunt for it. }
        misSamples := FCore.AspectMismatches(misCount, 5);
        Lines.Add('aspect_mismatch count=' + IntToStr(misCount) + ' samples=' +
          misSamples);
        misSamples := FCore.PolarityMismatches(misCount, 5);
        Lines.Add('polarity_mismatch count=' + IntToStr(misCount) + ' samples=' +
          misSamples);
        Lines.Add('csv=' + ExtractFileName(FLastAspectCsv));
        Lines.Add('csv2=' + ExtractFileName(FLastReviewCsv));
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
      RunGenerate;
      RunScore;
      if ShotArg = '' then
          ShotArg := ExeSideFile('screen.png');
      CaptureShot(ShotArg);
    end;

  { Show first, then work: a window that only appears after the first pass looks
    frozen. }
  Show;
  Application.ProcessMessages;
  SetStatus('正在生成评论并首次打分…');
  RunGenerate;
  RunScore;
  Application.Run;
end;

end.
