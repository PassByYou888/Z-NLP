unit _589_PackDesk;

{ _589 NLP data pack self check desk - LCL port of the Delphi demo
  _589_NLP_PackDesk (数据打包自检台).

  The claim the demo has to earn: the program directory holds no data directory, and six
  tables still load.  Here the tables travel in one zlib pack file next to the exe, with a
  header that records rows, raw bytes, packed bytes and two CRCs per table.  The desk then
  reads the pack back, decompresses every block, checks both CRCs, and only then runs one
  sentence through the unpacked tables.

  Porting note: the Delphi version takes its data from an RCDATA resource and unpacks it
  through Z.NLP.DataPack, which cannot be used under FPC 3.2.2 (porting KB, defect 58).
  The pack format here is written by hand, which also makes every number on the page
  measurable: pack bytes come from the file that was written, unpacked bytes from the
  blocks that came back.

  Everything the exe reads at start and writes at exit lives next to the exe and is named
  after it. }

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Forms, Controls, StdCtrls, ExtCtrls, Grids, Graphics, Dialogs,
  LCLType, Math, NLPDemo.Kit, _589_PackEngine;

type
  TPackDeskForm = class(TForm)
    PHeader: TPanel;
    LTitle: TLabel;
    LSub: TLabel;
    LHeaderState: TLabel;
    PCommand: TPanel;
    BtnRebuild: TButton;
    BtnRun: TButton;
    BtnSample: TButton;
    BtnExport: TButton;
    BtnExit: TButton;
    LCommandHint: TLabel;
    PInput: TPanel;
    LInputCaption: TLabel;
    MemoInput: TMemo;
    PBody: TPanel;
    GridTable: TStringGrid;
    MemoDetail: TMemo;
    PKpi: TPanel;
    LKpiPack: TLabel;
    LKpiHead: TLabel;
    LKpiPayload: TLabel;
    LKpiRatio: TLabel;
    LKpiCrc: TLabel;
    PStatus: TPanel;
    LStatus: TLabel;
    procedure FormCreate(Sender: TObject);
    procedure FormShow(Sender: TObject);
    procedure FormResize(Sender: TObject);
    procedure FormDestroy(Sender: TObject);
    procedure BtnRebuildClick(Sender: TObject);
    procedure BtnRunClick(Sender: TObject);
    procedure BtnSampleClick(Sender: TObject);
    procedure BtnExportClick(Sender: TObject);
    procedure BtnExitClick(Sender: TObject);
    procedure GridTableSelectCell(Sender: TObject; aCol, aRow: Integer;
      var CanSelect: Boolean);
  public
    procedure Run_Mode;
  private
    FEngine: TPackEngine;
    FSample: Integer;
    FLaying_Out: Boolean;
    function ReadSideFile(const Suffix: string): string;
    function DataFile: string;
    function PackFile: string;
    procedure EnsureStartupFile;
    procedure Push_Sample(const Index: Integer);
    procedure Push_From_File;
    procedure Run_Now;
    procedure Fill_Grid;
    procedure Fill_Detail(const Row_Index: Integer);
    procedure Refresh_Kpi;
    procedure LayoutDesk;
    procedure Fit_Columns;
    function Column_Sum: Integer;
    procedure SettlePaint;
    procedure ExportFiles(const Name_Tag: string);
    procedure DoSelftest;
    procedure DoClicks;
    procedure DoResize(const W, H: Integer);
    procedure FinishAutomation(const Suffix: string);
  end;

var
  PackDeskForm: TPackDeskForm;

implementation

{$R *.lfm}

const
  HDR_H = 56;
  CMD_H = 46;
  IN_H = 84;
  KPI_H = 44;
  STS_H = 22;
  COL_LINE = 44;
  COL_MIN = 60;
  COLOR_HEADER = 2960685;
  COLOR_COMMAND = 15790320;
  COLOR_PAPER = 16316664;
  COLOR_STATUS = 16448250;

{ Four sentences, each one changes the answer: a positive review, a negative one, a
  mixed one with a negation, and an empty line that must not pretend to be a sentence. }
const
  SENTENCES: array[0..3] of string = (
    '这家餐厅的菜品很新鲜，服务态度也特别好，就是上菜慢了点。',
    '装修一般，服务员态度冷淡，上菜久，菜也咸，不会再来。',
    '菜品不新鲜，味道一般，不过环境安静，价格便宜，还算值得。',
    '');

function Sentence_Caption(const Index: Integer): string;
begin
  case Index of
    0: Result := '句子一：褒贬混杂，整体偏褒（特别 + 好 被合成一次加分）';
    1: Result := '句子二：整体偏贬，否定词与负面词叠在一起';
    2: Result := '句子三：不新鲜 要靠否定词翻转，后面又转回褒';
  else
      Result := '句子四：空句子，分词必须老实报 0 个词';
  end;
end;

{ ------------------------------------------------------------------- files --- }

function TPackDeskForm.DataFile: string;
begin
  Result := ExeSideFile('data_sentence.txt');
end;

function TPackDeskForm.PackFile: string;
begin
  Result := ExeSideFile('tables.pack');
end;

{ Reads a side file byte by byte and drops a UTF-8 BOM, so the first token of a sentence
  is never a stray byte from a text editor. }
function TPackDeskForm.ReadSideFile(const Suffix: string): string;
var
  Path_: string;
  FS: TFileStream;
  B: TBytes;
  Skip: Integer;
begin
  Result := '';
  Path_ := ExeSideFile(Suffix);
  if not FileExists(Path_) then
      Exit;
  FS := TFileStream.Create(Path_, fmOpenRead or fmShareDenyWrite);
  try
    SetLength(B, FS.Size);
    if FS.Size > 0 then
        FS.ReadBuffer(B[0], FS.Size);
  finally
    FS.Free;
  end;
  Skip := 0;
  if (Length(B) >= 3) and (B[0] = $EF) and (B[1] = $BB) and (B[2] = $BF) then
      Skip := 3;
  SetLength(Result, Length(B) - Skip);
  if Length(Result) > 0 then
      Move(B[Skip], Result[1], Length(Result));
end;

procedure TPackDeskForm.EnsureStartupFile;
begin
  if not FileExists(DataFile) then
    begin
      SaveUtf8Text(DataFile, SENTENCES[0]);
      EvidenceNote('created ' + ExtractFileName(DataFile));
    end;
end;

{ ------------------------------------------------------------------ sample --- }

procedure TPackDeskForm.Push_Sample(const Index: Integer);
begin
  FSample := Index;
  MemoInput.Lines.Text := SENTENCES[Index];
  LHeaderState.Caption := Sentence_Caption(Index);
  EvidenceNote(Format('sentence %d loaded: %d chars', [Index, Length(MemoInput.Lines.Text)]));
end;

procedure TPackDeskForm.Push_From_File;
var
  S: string;
begin
  S := ReadSideFile('data_sentence.txt');
  if S = '' then
      S := SENTENCES[0];
  MemoInput.Lines.Text := S;
  EvidenceNote(Format('input from %s: %d chars', [ExtractFileName(DataFile), Length(S)]));
end;

{ --------------------------------------------------------------------- run --- }

{ The status sentence is written from the numbers the run produced: pack bytes against raw
  bytes, how many CRCs passed, and what the sentence pass actually found. }
procedure TPackDeskForm.Run_Now;
var
  Ratio: Integer;
begin
  FEngine.Pack_Path := PackFile;
  FEngine.Run_All(MemoInput.Lines.Text);
  Fill_Grid;
  Fill_Detail(0);
  Refresh_Kpi;
  Ratio := Pack_Ratio_Pct(FEngine.Raw_Bytes, FEngine.Pack_Bytes);
  if not FEngine.Got_Pack then
      LStatus.Caption := Format('包没通过自检：%d 张表里只有 %d 个 CRC 通过，%d 个不过（原因见轨迹）',
        [FEngine.Table_Count, FEngine.Crc_Pass, FEngine.Crc_Fail])
  else if FEngine.Tok.Count = 0 then
      LStatus.Caption := Format('包自检通过（%d 张表 / %d 个 CRC），但这句话分不出词：%s',
        [FEngine.Table_Count, FEngine.Crc_Pass, FEngine.Boot_Text])
  else
      LStatus.Caption := Format('包自检通过：%d 张表 / %d 个 CRC，包 %s 对原始 %s（%d%%），这句分出 %d 个词，褒贬 %s',
        [FEngine.Table_Count, FEngine.Crc_Pass,
         Pack_Bytes_Text(FEngine.Pack_Bytes), Pack_Bytes_Text(FEngine.Raw_Bytes), Ratio,
         FEngine.Tok.Count, FEngine.Polarity]);
  LStatus.Hint := LStatus.Caption;
end;

procedure TPackDeskForm.Fill_Grid;
var
  I, J: Integer;
  Head: array[0..4] of string;
begin
  Head[0] := '表';
  Head[1] := '条数';
  Head[2] := '原始';
  Head[3] := '包内';
  Head[4] := '用途';
  for J := 0 to 4 do
      GridTable.Cells[J, 0] := Head[J];
  GridTable.RowCount := Max(2, FEngine.Table_Count + 1);
  if FEngine.Table_Count = 0 then
    begin
      for J := 0 to 4 do
          GridTable.Cells[J, 1] := '—';
      GridTable.Row := 1;
      Exit;
    end;
  for I := 0 to FEngine.Table_Count - 1 do
    begin
      GridTable.Cells[0, I + 1] := FEngine.Table_Field(I, 0);
      GridTable.Cells[1, I + 1] := FEngine.Table_Field(I, 1);
      GridTable.Cells[2, I + 1] := FEngine.Table_Field(I, 2) + ' B';
      GridTable.Cells[3, I + 1] := FEngine.Table_Field(I, 3) + ' B';
      GridTable.Cells[4, I + 1] := FEngine.Table_Field(I, 4);
    end;
  GridTable.Row := 1;
end;

{ The right hand pane is the evidence: boot kind, per table record, the sentence pass, the
  notes a reader needs to trust the numbers, and the run trace. }
procedure TPackDeskForm.Fill_Detail(const Row_Index: Integer);
var
  S: TStringList;
  I, J, Raw, Zip_, Pct: Integer;
  Line: string;

  procedure Add(const Text: string);
  begin
    S.Add(Text);
  end;

begin
  S := TStringList.Create;
  try
    Add('== 数据通道 ==');
    Add('  状态：' + FEngine.Boot_Text);
    Add('  包文件：' + ExtractFileName(PackFile));
    Add(Format('  体积：%s（头部 %d B + 载荷 %d B），原始 %s',
      [Pack_Bytes_Text(FEngine.Pack_Bytes), FEngine.Header_Bytes,
       FEngine.Payload_Bytes, Pack_Bytes_Text(FEngine.Raw_Bytes)]));
    Add(Format('  校验：%d 个 CRC 通过，%d 个不过；头部 %s',
      [FEngine.Crc_Pass, FEngine.Crc_Fail,
       IfThenStr(FEngine.Head_Ok, '可读', '不可读')]));
    Add('');
    Add('== 表 ==');
    for I := 0 to FEngine.Table_Count - 1 do
      begin
        Raw := StrToIntDef(FEngine.Table_Field(I, 2), 0);
        Zip_ := StrToIntDef(FEngine.Table_Field(I, 3), 0);
        Pct := Pack_Ratio_Pct(Raw, Zip_);
        Line := Format('  %s：%s 条，原始 %d B，包内 %d B（%d%%）',
          [FEngine.Table_Field(I, 0), FEngine.Table_Field(I, 1), Raw, Zip_, Pct]);
        if Zip_ > Raw then
            Line := Line + '  ← 这一块压完反而更大，小块的 zlib 头部开销压不住';
        Add(Line);
      end;
    Add('');
    Add('== 这句话 ==');
    Add(Format('  分词：%d 个', [FEngine.Tok.Count]));
    Add('    ' + FEngine.Tokens);
    Add(Format('  关键词：%d 个（tf*idf 排序，最多 8 个）', [FEngine.Kw.Count]));
    Add('    ' + FEngine.Keywords);
    Add(Format('  褒贬：%s，得分 %.3f', [FEngine.Polarity, FEngine.Score]));
    Add('');
    if (Row_Index >= 0) and (Row_Index < FEngine.Table_Count) then
      begin
        Add(Format('== 当前选中第 %d 张：%s ==', [Row_Index + 1,
          FEngine.Table_Field(Row_Index, 0)]));
        Add('  用途：' + FEngine.Table_Field(Row_Index, 4));
        Add('  条数：' + FEngine.Table_Field(Row_Index, 1));
        Add(Format('  原始 %s B，包内 %s B', [FEngine.Table_Field(Row_Index, 2),
          FEngine.Table_Field(Row_Index, 3)]));
        Add('');
      end;
    Add('== 判断依据 ==');
    for I := 0 to FEngine.Notes.Count - 1 do
        Add('  ' + FEngine.Notes[I]);
    Add('');
    Add('== 运行轨迹 ==');
    for I := 0 to FEngine.Log_.Count - 1 do
        Add('  ' + FEngine.Log_[I]);
    Add('');
    Add('== 逐词情感 ==');
    J := 0;
    for I := 0 to FEngine.Log_.Count - 1 do
        if Pos('情感：', FEngine.Log_[I]) > 0 then
          begin
            Add('  ' + FEngine.Log_[I]);
            Inc(J);
          end;
    if J = 0 then
        Add('  （这句话没有命中任何情感词）');
    MemoDetail.Lines.Text := S.Text;
  finally
    S.Free;
  end;
end;

procedure TPackDeskForm.Refresh_Kpi;
var
  Ratio: Integer;
begin
  Ratio := Pack_Ratio_Pct(FEngine.Raw_Bytes, FEngine.Pack_Bytes);
  LKpiPack.Caption := Format('包体积 %s', [Pack_Bytes_Text(FEngine.Pack_Bytes)]);
  LKpiHead.Caption := Format('头部 %d B', [FEngine.Header_Bytes]);
  LKpiPayload.Caption := Format('载荷 %s', [Pack_Bytes_Text(FEngine.Payload_Bytes)]);
  LKpiRatio.Caption := Format('压缩 %d%%', [Ratio]);
  LKpiCrc.Caption := Format('校验 %d/%d', [FEngine.Crc_Pass,
    FEngine.Crc_Pass + FEngine.Crc_Fail]);
  if Ratio <= 100 then
      LKpiRatio.Font.Color := $00206B20
  else
      LKpiRatio.Font.Color := $002020B0;
end;

{ ------------------------------------------------------------------ layout --- }

procedure TPackDeskForm.LayoutDesk;
var
  W, H, Body_Top, Body_H, Grid_W, Detail_X, Slot, I: Integer;
begin
  W := ClientWidth;
  H := ClientHeight;

  PHeader.SetBounds(0, 0, W, HDR_H);
  LSub.Width := W - LHeaderState.Width - 40;
  if LSub.Width < 200 then
      LSub.Width := 200;
  BtnRebuild.Left := 12;
  BtnRun.Left := BtnRebuild.Left + BtnRebuild.Width + 12;
  BtnSample.Left := BtnRun.Left + BtnRun.Width + 12;
  BtnExport.Left := BtnSample.Left + BtnSample.Width + 12;
  BtnExit.Left := W - BtnExit.Width - 12;
  LHeaderState.Left := W - LHeaderState.Width - 16;
  LHeaderState.Top := 18;

  PCommand.SetBounds(0, HDR_H, W, CMD_H);
  LCommandHint.Top := 16;
  LCommandHint.Left := BtnExit.Left - LCommandHint.Width - 16;
  LCommandHint.Visible := LCommandHint.Left > BtnExport.Left + BtnExport.Width + 16;

  PInput.SetBounds(0, HDR_H + CMD_H, W, IN_H);
  MemoInput.SetBounds(14, 26, W - 28, IN_H - 32);

  Body_Top := HDR_H + CMD_H + IN_H;
  Body_H := H - Body_Top - KPI_H - STS_H - 8;
  if Body_H < 160 then
      Body_H := 160;
  PBody.SetBounds(0, Body_Top, W, Body_H);
  Grid_W := W * 56 div 100;
  if Grid_W > W - 250 then
      Grid_W := W - 250;
  if Grid_W < 380 then
      Grid_W := 380;
  GridTable.SetBounds(0, 0, Grid_W, Body_H);
  { sized by this pass, so the split holds at every window width }
  Detail_X := Grid_W + 6;
  MemoDetail.SetBounds(Detail_X, 0, W - Detail_X, Body_H);

  PKpi.SetBounds(0, H - STS_H - KPI_H, W, KPI_H);
  Slot := (W - 32) div 5;
  for I := 0 to 4 do
      case I of
        0: LKpiPack.Left := 16 + I * Slot;
        1: LKpiHead.Left := 16 + I * Slot;
        2: LKpiPayload.Left := 16 + I * Slot;
        3: LKpiRatio.Left := 16 + I * Slot;
        4: LKpiCrc.Left := 16 + I * Slot;
      end;

  PStatus.SetBounds(0, H - STS_H, W, STS_H);
  LStatus.Top := 2;
  LStatus.Width := W - 20;
  if LStatus.Width < 200 then
      LStatus.Width := 200;

  { twice: the first pass can raise a scroll bar, which changes ClientWidth again }
  Fit_Columns;
  Fit_Columns;
end;

procedure TPackDeskForm.Fit_Columns;
var
  Rest, I, W: Integer;
const
  RATIO: array[1..4] of Integer = (120, 70, 90, 90);
begin
  if GridTable.ColCount < 5 then
      Exit;
  Rest := GridTable.ClientWidth - COL_LINE - 4 * COL_MIN;
  if Rest < 0 then
      Rest := 0;
  GridTable.ColWidths[0] := COL_LINE;
  for I := 1 to 4 do
    begin
      W := COL_MIN + Rest * RATIO[I] div 370;
      if W < COL_MIN then
          W := COL_MIN;
      GridTable.ColWidths[I] := W;
    end;
  W := 0;
  for I := 0 to 3 do
      Inc(W, GridTable.ColWidths[I]);
  Rest := GridTable.ClientWidth - W;
  if Rest >= COL_MIN then
      GridTable.ColWidths[4] := Rest
  else
      GridTable.ColWidths[4] := COL_MIN;
end;

function TPackDeskForm.Column_Sum: Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to GridTable.ColCount - 1 do
      Inc(Result, GridTable.ColWidths[I]);
end;

procedure TPackDeskForm.SettlePaint;
var
  I: Integer;
begin
  for I := 1 to 6 do
    begin
      Update;
      Repaint;
      Application.ProcessMessages;
      Sleep(25);
    end;
end;

procedure TPackDeskForm.ExportFiles(const Name_Tag: string);
var
  Csv, Txt: TStringList;
  I, J: Integer;
  Line, Cell: string;
begin
  Csv := TStringList.Create;
  Txt := TStringList.Create;
  try
    Csv.Add('表,条数,原始字节,包内字节,用途');
    for I := 0 to FEngine.Table_Count - 1 do
      begin
        Line := '';
        for J := 0 to 4 do
          begin
            Cell := GridTable.Cells[J, I + 1];
            Cell := StringReplace(Cell, '"', '""', [rfReplaceAll]);
            if (Pos(',', Cell) > 0) or (Pos('"', Cell) > 0) then
                Cell := '"' + Cell + '"';
            if J > 0 then
                Line := Line + ',';
            Line := Line + Cell;
          end;
        Csv.Add(Line);
      end;
    SaveUtf8Text(ExeSideFile(Name_Tag + '.csv'), Csv.Text);

    Txt.Add('# _589 NLP data pack self check desk');
    Txt.Add(Format('boot=%s pack=%d raw=%d header=%d payload=%d ratio=%d crc_pass=%d crc_fail=%d',
      [Pack_Kind_Text(FEngine.Boot), FEngine.Pack_Bytes, FEngine.Raw_Bytes,
       FEngine.Header_Bytes, FEngine.Payload_Bytes,
       Pack_Ratio_Pct(FEngine.Raw_Bytes, FEngine.Pack_Bytes),
       FEngine.Crc_Pass, FEngine.Crc_Fail]));
    Txt.Add('');
    Txt.Add('[tables]');
    for I := 0 to FEngine.Tables.Count - 1 do
        Txt.Add(FEngine.Tables[I]);
    Txt.Add('');
    Txt.Add('[sentence]');
    Txt.Add('  text=' + MemoInput.Lines.Text);
    Txt.Add(Format('  tokens=%d %s', [FEngine.Tok.Count, FEngine.Tokens]));
    Txt.Add(Format('  keywords=%d %s', [FEngine.Kw.Count, FEngine.Keywords]));
    Txt.Add(Format('  sentiment=%s %.3f', [FEngine.Polarity, FEngine.Score]));
    Txt.Add('');
    Txt.Add('[log]');
    for I := 0 to FEngine.Log_.Count - 1 do
        Txt.Add(FEngine.Log_[I]);
    SaveUtf8Text(ExeSideFile(Name_Tag + '.txt'), Txt.Text);
    EvidenceNote(Format('exported %s.csv / %s.txt', [Name_Tag, Name_Tag]));
  finally
    Csv.Free;
    Txt.Free;
  end;
end;

{ ---------------------------------------------------------------- plumbing --- }

procedure TPackDeskForm.FormCreate(Sender: TObject);
begin
  FEngine := TPackEngine.Create;
  FEngine.Pack_Path := PackFile;
  FSample := 0;
  EvidenceNote('form create');

  ApplyReadablePalette(Self);
  PHeader.Color := COLOR_HEADER;
  PHeader.ParentBackground := False;
  LTitle.Font.Color := clWhite;
  LSub.Font.Color := $00E0E0E0;
  LHeaderState.Font.Color := $00E0E0E0;
  PCommand.Color := COLOR_COMMAND;
  PCommand.ParentBackground := False;
  PKpi.Color := COLOR_COMMAND;
  PKpi.ParentBackground := False;
  PStatus.Color := COLOR_STATUS;
  PStatus.ParentBackground := False;
  MemoDetail.Color := COLOR_PAPER;
  MemoInput.Font.Name := 'Microsoft YaHei UI';

  LTitle.Caption := '数据打包自检台';
  LSub.Caption := '用途：六张表打成 zlib 包放 exe 同目录，再读回来逐块核对 CRC，最后用解出来的表跑一句话。';
  LHeaderState.Caption := '包 → 校验 → 分词';
  LInputCaption.Caption := '要分析的句子：换一句再点"重跑"，分词 / 关键词 / 褒贬都会跟着变';
  LCommandHint.Caption := '重建包 → 看每张表的原始与包内字节 → 选表看明细';
  LKpiPack.Caption := '包体积 —';
  LKpiHead.Caption := '头部 —';
  LKpiPayload.Caption := '载荷 —';
  LKpiRatio.Caption := '压缩 —';
  LKpiCrc.Caption := '校验 —';
  LStatus.Caption := '就绪：先点"重建包"，再点"重跑"，然后看下表与右栏。';
  LStatus.Hint := LStatus.Caption;

  { labels sit on coloured bands: a non transparent label paints its own white
    box, which is what makes a KPI strip look like a row of blank cards }
  LTitle.Transparent := True;
  LSub.Transparent := True;
  LHeaderState.Transparent := True;
  LCommandHint.Transparent := True;
  LInputCaption.Transparent := True;
  LKpiPack.Transparent := True;
  LKpiHead.Transparent := True;
  LKpiPayload.Transparent := True;
  LKpiRatio.Transparent := True;
  LKpiCrc.Transparent := True;
  LStatus.Transparent := True;
  PInput.Color := COLOR_PAPER;
  EnsureStartupFile;
  GridTable.RowCount := 2;
  LayoutDesk;
  EvidenceNote('form create done');
end;

procedure TPackDeskForm.FormShow(Sender: TObject);
begin
  if HasArg('--selftest') or HasArg('--clicks') or (ArgValue('--resize=') <> '') or
     (ArgValue('--shot=') <> '') then
      Exit;
  Push_From_File;
  LayoutDesk;
  Run_Now;
end;

procedure TPackDeskForm.FormDestroy(Sender: TObject);
begin
  FreeAndNil(FEngine);
end;

{ The window is resizable, so the geometry has to be recomputed whenever it changes.
  LayoutDesk is written against ClientWidth/ClientHeight, which means the whole desk follows the
  window instead of keeping the size it was built with.  FLaying_Out stops the recursion that
  would otherwise happen when Fit_Columns widens the grid and that changes the client area again. }
procedure TPackDeskForm.FormResize(Sender: TObject);
begin
  if FLaying_Out then
      Exit;
  if csDestroying in ComponentState then
      Exit;
  FLaying_Out := True;
  try
    LayoutDesk;
  finally
    FLaying_Out := False;
  end;
end;

{ Deleting the pack and running again is the only way to see the build path once the file
  exists, and it is what a user does after editing the tables. }
procedure TPackDeskForm.BtnRebuildClick(Sender: TObject);
begin
  if FileExists(PackFile) then
    begin
      DeleteFile(PackFile);
      EvidenceNote('pack deleted for rebuild: ' + ExtractFileName(PackFile));
    end;
  Run_Now;
  LStatus.Caption := '已重建包：' + LStatus.Caption;
  LStatus.Hint := LStatus.Caption;
end;

procedure TPackDeskForm.BtnRunClick(Sender: TObject);
begin
  Run_Now;
end;

procedure TPackDeskForm.BtnSampleClick(Sender: TObject);
begin
  Push_Sample((FSample + 1) mod 4);
  Run_Now;
end;

procedure TPackDeskForm.BtnExportClick(Sender: TObject);
begin
  ExportFiles('export');
  LStatus.Caption := '已导出 ' + ExtractFileName(ExeSideFile('export.csv'));
  LStatus.Hint := LStatus.Caption;
end;

procedure TPackDeskForm.BtnExitClick(Sender: TObject);
begin
  Close;
end;

procedure TPackDeskForm.GridTableSelectCell(Sender: TObject; aCol, aRow: Integer;
  var CanSelect: Boolean);
begin
  CanSelect := True;
  if aRow >= 1 then
      Fill_Detail(aRow - 1);
end;

procedure TPackDeskForm.Run_Mode;
var
  R, Shot: string;
  P, W, H: Integer;
begin
  if HasArg('--selftest') then
    begin
      DoSelftest;
      Exit;
    end;
  if HasArg('--clicks') then
    begin
      DoClicks;
      Exit;
    end;
  R := ArgValue('--resize=');
  if R <> '' then
    begin
      P := Pos('x', LowerCase(R));
      if P = 0 then
          P := Pos('*', R);
      if P > 0 then
        begin
          W := StrToIntDef(Copy(R, 1, P - 1), 0);
          H := StrToIntDef(Copy(R, P + 1, Length(R)), 0);
          if (W >= 640) and (H >= 480) then
            begin
              DoResize(W, H);
              Exit;
            end;
        end;
      EvidenceNote('resize argument not understood: ' + R);
    end;
  Shot := ArgValue('--shot=');
  if Shot <> '' then
    begin
      Push_Sample(0);
      LayoutDesk;
      Run_Now;
      SettlePaint;
      if SaveFormPng(Self, Shot) then
          EvidenceNote('shot ' + Shot);
      Close;
    end;
end;

{ ----------------------------------------------------------------- harness --- }

procedure TPackDeskForm.FinishAutomation(const Suffix: string);
begin
  LayoutDesk;
  SettlePaint;
  SaveFormShot(Self, Suffix + '.png');
  EvidenceNote('shot ' + Suffix + '.png written');
  Close;
end;

procedure TPackDeskForm.DoSelftest;
var
  Chk: TPortChecks;
  S, Tamper: string;
  I: Integer;
  B: TBytes;
  FS: TFileStream;

  procedure C(const Name: string; const Ok: Boolean; const Detail: string);
  begin
    Chk.Check(Name, Ok, Detail);
  end;

begin
  Chk := TPortChecks.Create;
  try
    // --- the primitives first: a wrong CRC makes every later "verified" claim worthless --
    C('crc-known', Crc32_Of('123456789') = $CBF43926,
      IntToHex(Crc32_Of('123456789'), 8));
    C('crc-empty', Crc32_Of('') = 0, IntToHex(Crc32_Of(''), 8));
    C('ratio-half', Pack_Ratio_Pct(1000, 500) = 50, IntToStr(Pack_Ratio_Pct(1000, 500)));
    C('ratio-zero', Pack_Ratio_Pct(0, 500) = 0, IntToStr(Pack_Ratio_Pct(0, 500)));
    C('bytes-text-kb', Pos('KB', Pack_Bytes_Text(2048)) > 0, Pack_Bytes_Text(2048));
    C('kind-built', Pos('造出包', Pack_Kind_Text(bkBuilt)) > 0, Pack_Kind_Text(bkBuilt));
    C('kind-loaded', Pos('命中', Pack_Kind_Text(bkLoaded)) > 0, Pack_Kind_Text(bkLoaded));

    // --- build path ---
    if FileExists(PackFile) then
        DeleteFile(PackFile);
    Push_Sample(0);
    Run_Now;
    C('build-kind', FEngine.Boot = bkBuilt, Pack_Kind_Text(FEngine.Boot));
    C('build-file', FileExists(PackFile), ExtractFileName(PackFile));
    C('build-pack-bytes', FEngine.Pack_Bytes > 1000, IntToStr(FEngine.Pack_Bytes));
    C('build-raw-bytes', FEngine.Raw_Bytes = 1728, IntToStr(FEngine.Raw_Bytes));
    C('build-shrinks', FEngine.Pack_Bytes < FEngine.Raw_Bytes,
      Format('%d < %d', [FEngine.Pack_Bytes, FEngine.Raw_Bytes]));
    C('build-ratio', Pack_Ratio_Pct(FEngine.Raw_Bytes, FEngine.Pack_Bytes) = 87,
      IntToStr(Pack_Ratio_Pct(FEngine.Raw_Bytes, FEngine.Pack_Bytes)));
    C('build-header', FEngine.Header_Bytes > 100, IntToStr(FEngine.Header_Bytes));
    C('build-tables', FEngine.Table_Count = 6, IntToStr(FEngine.Table_Count));
    C('build-crc-pass', FEngine.Crc_Pass = 6, IntToStr(FEngine.Crc_Pass));
    C('build-crc-fail', FEngine.Crc_Fail = 0, IntToStr(FEngine.Crc_Fail));
    C('build-head-ok', FEngine.Head_Ok, 'header readable');
    C('build-got-pack', FEngine.Got_Pack, 'pack accepted');

    // --- the six tables, by name and row count ---
    C('t0-name', FEngine.Table_Field(0, 0) = '停用词', FEngine.Table_Field(0, 0));
    C('t0-rows', FEngine.Table_Field(0, 1) = '39', FEngine.Table_Field(0, 1));
    C('t1-name', FEngine.Table_Field(1, 0) = '词频表', FEngine.Table_Field(1, 0));
    C('t1-rows', FEngine.Table_Field(1, 1) = '82', FEngine.Table_Field(1, 1));
    C('t2-name', FEngine.Table_Field(2, 0) = '领域词表', FEngine.Table_Field(2, 0));
    C('t2-rows', FEngine.Table_Field(2, 1) = '6', FEngine.Table_Field(2, 1));
    C('t3-name', FEngine.Table_Field(3, 0) = 'IDF 表', FEngine.Table_Field(3, 0));
    C('t4-name', FEngine.Table_Field(4, 0) = '情感词表', FEngine.Table_Field(4, 0));
    C('t5-name', FEngine.Table_Field(5, 0) = '否定程度词', FEngine.Table_Field(5, 0));
    C('t5-grows', StrToInt(FEngine.Table_Field(5, 3)) > StrToInt(FEngine.Table_Field(5, 2)),
      Format('%s > %s', [FEngine.Table_Field(5, 3), FEngine.Table_Field(5, 2)]));

    // --- the sentence pass on the unpacked tables ---
    C('s0-tokens', FEngine.Tok.Count = 8, IntToStr(FEngine.Tok.Count));
    C('s0-token-text', FEngine.Tokens = '餐厅 / 菜品 / 新鲜 / 服务态度 / 特别 / 好 / 上菜 / 慢',
      FEngine.Tokens);
    C('s0-domain-merge', Pos('服务态度', FEngine.Tokens) > 0, 'domain term kept whole');
    C('s0-stopword-gone', Pos('的', FEngine.Tokens) = 0, 'stop word removed');
    C('s0-score', Abs(FEngine.Score - 1.4) < 0.001, FormatFloat('0.000', FEngine.Score));
    C('s0-polarity', FEngine.Polarity = '褒', FEngine.Polarity);
    C('s0-keywords', FEngine.Kw.Count = 8, IntToStr(FEngine.Kw.Count));
    C('s0-kw-first', FEngine.Keywords.StartsWith('新鲜'), FEngine.Keywords);
    C('s0-ready', FEngine.Ready, 'sentence pass ran');
    C('s0-grid-rows', GridTable.RowCount = 7, IntToStr(GridTable.RowCount));
    C('s0-grid-cell', GridTable.Cells[0, 2] = '词频表', GridTable.Cells[0, 2]);
    C('s0-kpi-pack', Pos('包体积', LKpiPack.Caption) = 1, LKpiPack.Caption);
    C('s0-kpi-ratio', Pos('87%', LKpiRatio.Caption) > 0, LKpiRatio.Caption);
    C('s0-kpi-crc', Pos('6/6', LKpiCrc.Caption) > 0, LKpiCrc.Caption);
    C('s0-status', Pos('包自检通过', LStatus.Caption) = 1, LStatus.Caption);

    // --- second run must hit the file and not rebuild ---
    Run_Now;
    C('rerun-kind', FEngine.Boot = bkLoaded, Pack_Kind_Text(FEngine.Boot));
    C('rerun-no-build', FEngine.Build_MS = 0, IntToStr(FEngine.Build_MS));
    C('rerun-crc', FEngine.Crc_Pass = 6, IntToStr(FEngine.Crc_Pass));
    C('rerun-tokens', FEngine.Tok.Count = 8, IntToStr(FEngine.Tok.Count));

    // --- a negative sentence, and one where a negation flips the sign ---
    Push_Sample(1);
    Run_Now;
    C('s1-polarity', FEngine.Polarity = '贬', FEngine.Polarity);
    C('s1-score-negative', FEngine.Score < 0, FormatFloat('0.000', FEngine.Score));
    Push_Sample(2);
    Run_Now;
    C('s2-negation', (Pos('不', FEngine.Tokens) > 0) and (Pos('新鲜', FEngine.Tokens) > 0),
      FEngine.Tokens);
    C('s2-negation-flip', Pos('新鲜 权重 -1.00', FEngine.Log_.Text) > 0, 'negation flipped the sign');
    C('s2-polarity', FEngine.Polarity = '褒', FEngine.Polarity);
    Push_Sample(3);
    Run_Now;
    C('s3-empty-tokens', FEngine.Tok.Count = 0, IntToStr(FEngine.Tok.Count));
    C('s3-empty-status', Pos('分不出词', LStatus.Caption) > 0, LStatus.Caption);
    C('s3-pack-still-ok', FEngine.Crc_Pass = 6, IntToStr(FEngine.Crc_Pass));

    // --- a tampered pack must be caught, then rebuilt, then work again ---
    Tamper := ExeSideFile('tamper.pack');
    FEngine.Pack_Path := Tamper;
    if FileExists(Tamper) then
        DeleteFile(Tamper);
    FEngine.Run_All(SENTENCES[0]);
    C('tamper-built', FEngine.Got_Pack and (FEngine.Boot = bkBuilt), Pack_Kind_Text(FEngine.Boot));
    FS := TFileStream.Create(Tamper, fmOpenReadWrite);
    try
      SetLength(B, 4);
      FS.Position := 40;
      FS.ReadBuffer(B[0], 4);
      B[0] := B[0] xor $5A;
      FS.Position := 40;
      FS.WriteBuffer(B[0], 4);
    finally
      FS.Free;
    end;
    FEngine.Run_All(SENTENCES[0]);
    C('tamper-caught', (FEngine.Crc_Fail > 0) or (FEngine.Boot = bkBuilt),
      Format('fail=%d kind=%s', [FEngine.Crc_Fail, Pack_Kind_Text(FEngine.Boot)]));
    C('tamper-recovered', FEngine.Got_Pack, 'usable again after the rebuild');
    C('tamper-rebuilt-log', Pos('包损坏', FEngine.Log_.Text) > 0, 'rebuild named in the trace');
    FEngine.Pack_Path := PackFile;
    Push_Sample(0);
    Run_Now;

    // --- selection drives the right pane ---
    Fill_Detail(2);
    S := MemoDetail.Lines.Text;
    C('detail-selected', Pos('当前选中第 3 张', S) > 0, 'row 3 named');
    C('detail-purpose', Pos('行业术语', S) > 0, 'purpose shown');
    C('detail-header', Pos('头部', S) > 0, 'header bytes shown');
    C('detail-notes', Pos('判断依据', S) > 0, 'notes present');
    C('detail-trace', Pos('运行轨迹', S) > 0, 'trace present');
    C('detail-selected-bytes', Pos('包内 100 B', S) > 0, 'row 3 packed bytes');

    // --- export ---
    ExportFiles('export');
    C('export-csv', FileExists(ExeSideFile('export.csv')), 'export.csv');
    C('export-txt', FileExists(ExeSideFile('export.txt')), 'export.txt');
    S := ReadSideFile('export.csv');
    C('export-csv-head', Pos('表,条数,原始字节,包内字节,用途', S) > 0, 'csv header');
    C('export-csv-row', Pos('领域词表', S) > 0, 'table row');
    S := ReadSideFile('export.txt');
    C('export-txt-crc', Pos('crc_pass=6', S) > 0, 'crc recorded');
    C('export-txt-tokens', Pos('tokens=8', S) > 0, 'tokens recorded');

    EvidenceNote(Chk.Report);
    SaveUtf8Text(ExeSideFile('selftest.txt'), Chk.Report);
  finally
    Chk.Free;
  end;
  FinishAutomation('selftest');
end;

procedure TPackDeskForm.DoClicks;
var
  Chk: TPortChecks;
  Can: Boolean;

  procedure C(const Name: string; const Ok: Boolean; const Detail: string);
  begin
    Chk.Check(Name, Ok, Detail);
  end;

begin
  Chk := TPortChecks.Create;
  try
    LayoutDesk;
    C('boot-status', Pos('就绪', LStatus.Caption) > 0, LStatus.Caption);

    // click 1: rebuild the pack from scratch
    BtnRebuildClick(nil);
    C('click-rebuild', Pos('已重建包', LStatus.Caption) = 1, LStatus.Caption);
    C('click-rebuild-rows', GridTable.RowCount = 7, IntToStr(GridTable.RowCount));
    C('click-rebuild-kpi', Pos('6/6', LKpiCrc.Caption) > 0, LKpiCrc.Caption);

    // click 2: run again, which must hit the pack file instead of rebuilding
    BtnRunClick(nil);
    C('click-rerun', Pos('包自检通过', LStatus.Caption) = 1, LStatus.Caption);
    C('click-rerun-kind', Pos('命中', MemoDetail.Lines.Text) > 0, 'cache hit named');

    // click 3: the negative sentence
    BtnSampleClick(nil);
    C('click-s1', Pos('句子二', LHeaderState.Caption) = 1, LHeaderState.Caption);
    C('click-s1-polarity', Pos('褒贬：贬', MemoDetail.Lines.Text) > 0, 'negative verdict');

    // click 4: the negated sentence
    BtnSampleClick(nil);
    C('click-s2', Pos('情感：新鲜 权重 -1.00', MemoDetail.Lines.Text) > 0,
      'negation flipped the sign of 新鲜');
    // click 5: the empty sentence
    BtnSampleClick(nil);
    C('click-s3-empty', Pos('分不出词', LStatus.Caption) > 0, LStatus.Caption);
    C('click-s3-tokens', Pos('分词：0 个', MemoDetail.Lines.Text) > 0, 'zero tokens reported');

    // click 6: back to the good sentence and pick the growing table
    BtnSampleClick(nil);
    Can := True;
    GridTable.Row := 6;
    GridTableSelectCell(GridTable, 0, 6, Can);
    C('click-row6', Pos('当前选中第 6 张', MemoDetail.Lines.Text) > 0, 'row 6 selected');
    C('click-row6-grow', Pos('反而更大', MemoDetail.Lines.Text) > 0, 'small block named');

    // click 7: export
    BtnExportClick(nil);
    C('click-export', FileExists(ExeSideFile('export.csv')), 'export.csv');
    C('click-export-status', Pos('已导出', LStatus.Caption) = 1, LStatus.Caption);

    // click 8: leave the session with the first table selected and the good sentence run
    GridTable.Row := 1;
    GridTableSelectCell(GridTable, 0, 1, Can);
    BtnRunClick(nil);
    C('click-final', Pos('分词：8 个', MemoDetail.Lines.Text) > 0, 'eight tokens');

    EvidenceNote(Chk.Report);
    SaveUtf8Text(ExeSideFile('clicks.txt'), Chk.Report);
  finally
    Chk.Free;
  end;
  FinishAutomation('clicks');
end;

procedure TPackDeskForm.DoResize(const W, H: Integer);
var
  Chk: TPortChecks;
  Need: Integer;

  procedure C(const Name: string; const Ok: Boolean; const Detail: string);
  begin
    Chk.Check(Name, Ok, Detail);
  end;

begin
  Chk := TPortChecks.Create;
  try
    Push_Sample(0);
    Width := W;
    Height := H;
    LayoutDesk;
    Run_Now;
    SettlePaint;
    Need := Column_Sum;
    C('resize-applied', (ClientWidth = W) and (ClientHeight = H),
      Format('%dx%d', [ClientWidth, ClientHeight]));
    C('resize-cols-fit', Need <= GridTable.ClientWidth,
      Format('cols=%d client=%d', [Need, GridTable.ClientWidth]));
    C('resize-cols-exact', Need = GridTable.ClientWidth,
      Format('cols=%d client=%d', [Need, GridTable.ClientWidth]));
    C('resize-grid-visible', (GridTable.Width > 300) and (GridTable.Height > 140),
      Format('%dx%d', [GridTable.Width, GridTable.Height]));
    C('resize-detail-visible', MemoDetail.Width > 240, IntToStr(MemoDetail.Width));
    C('resize-no-overlap', MemoDetail.Left >= GridTable.Width,
      Format('%d vs %d', [MemoDetail.Left, GridTable.Width]));
    C('resize-status-bottom', PStatus.Top + PStatus.Height = ClientHeight,
      Format('%d vs %d', [PStatus.Top + PStatus.Height, ClientHeight]));
    C('resize-kpi-visible', PKpi.Width = ClientWidth, IntToStr(PKpi.Width));
    C('resize-input-whole', MemoInput.Height >= 40, IntToStr(MemoInput.Height));
    C('resize-run-still-ok', (FEngine.Table_Count = 6) and (FEngine.Crc_Fail = 0),
      Format('%d/%d', [FEngine.Crc_Pass, FEngine.Crc_Fail]));
    EvidenceNote(Format('resize %dx%d: cols=%d client=%d', [W, H, Need, GridTable.ClientWidth]));
    EvidenceNote(Chk.Report);
    SaveUtf8Text(ExeSideFile('resize.txt'), Chk.Report);
  finally
    Chk.Free;
  end;
  FinishAutomation('resize');
end;

initialization

end.
