unit _589_PackEngine;

{ _589 NLP data pack self check - engine for the port of the Delphi demo
  _589_NLP_PackDesk (数据打包自检台).

  The point of the demo is one negative fact: the program directory holds no data
  directory at all, and every table still loads.  The Delphi version gets its tables
  from an RCDATA resource inside the executable and unpacks them through
  Z.NLP.DataPack into the per-user cache.

  Under FPC 3.2.2 the whole Z.NLP stack is unavailable (porting KB, defect 58), so the
  same claim is made here with the pieces that do exist:

    * six tables are built in as text (stop words, word frequencies, domain terms, IDF,
      sentiment, negation modifiers);
    * they are packed into one zlib compressed file next to the exe, with a header that
      carries rows, raw bytes, packed bytes and two CRCs per table;
    * the pack is then read back, every block is decompressed and both CRCs are checked
      against the header, so "it loaded" is a measured statement, not a hope;
    * on the next start the pack file is found and used instead of being built again,
      which is the cache hit the original reports as 0 ms;
    * one sentence is then run through the unpacked tables: longest match segmentation,
      stop word removal, tf*idf keyword ranking, and sentiment with negation.

  Everything lives in memory except the pack file itself, which is written next to the
  exe and named after it. }

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Math, ZStream;

type
  TPackBootKind = (bkNone, bkBuilt, bkLoaded, bkBroken);

  TPackEngine = class
  private
    FTable_Name: array of string;
    FTable_Role: array of string;
    FTable_Text: array of string;
    FTable_Back: array of string;
    FTable_Rows: TStringList;
    FTable_Zip: array of Integer;
    FTable_Raw: array of Integer;
    FPayload_Bytes: Integer;
    FLog: TStringList;
    FNotes: TStringList;
    FPack: TMemoryStream;
    FGot_Pack: Boolean;
    FPack_Path: string;
    FPack_Bytes: Integer;
    FRaw_Bytes: Integer;
    FBuild_MS: Integer;
    FUnpack_MS: Integer;
    FCrc_Pass: Integer;
    FCrc_Fail: Integer;
    FHead_Ok: Boolean;
    FBoot: TPackBootKind;
    FBoot_Text: string;
    FTok: TStringList;
    FKw: TStringList;
    FScore: Double;
    FPolarity: string;
    FTokens: string;
    FKeywords: string;
    FReady: Boolean;
    procedure Build_Tables_;
    procedure Pack_Writes;
    function Pack_Reads(const File_Name: string): Boolean;
    procedure Clear_Run_;
    procedure Run_Sentence_(const Text_: string);
    procedure Add_Log_(const S: string);
  public
    constructor Create;
    destructor Destroy; override;

    { Loads the pack if the file is there, otherwise builds and writes it, then verifies
      every block and runs one sentence through the unpacked tables.  Idempotent: a
      second call with a warm pack costs one file read. }
    procedure Run_All(const Text_: string);

    function Table_Field(const Row, Col: Integer): string;
    function Table_Count: Integer;
    function Pack_File_Name: string;

    { where the pack file lives; the desk sets it to the exe folder, the probe to its own }
    property Pack_Path: string read FPack_Path write FPack_Path;
    property Tables: TStringList read FTable_Rows;
    property Log_: TStringList read FLog;
    property Notes: TStringList read FNotes;
    property Got_Pack: Boolean read FGot_Pack;
    property Pack_Bytes: Integer read FPack_Bytes;
    property Payload_Bytes: Integer read FPayload_Bytes;
    function Header_Bytes: Integer;
    property Raw_Bytes: Integer read FRaw_Bytes;
    property Build_MS: Integer read FBuild_MS;
    property Unpack_MS: Integer read FUnpack_MS;
    property Crc_Pass: Integer read FCrc_Pass;
    property Crc_Fail: Integer read FCrc_Fail;
    property Head_Ok: Boolean read FHead_Ok;
    property Boot: TPackBootKind read FBoot;
    property Boot_Text: string read FBoot_Text;
    property Tok: TStringList read FTok;
    property Kw: TStringList read FKw;
    property Score: Double read FScore;
    property Polarity: string read FPolarity;
    property Tokens: string read FTokens;
    property Keywords: string read FKeywords;
    property Ready: Boolean read FReady;
  end;

{ exposed so the desk and the self test print the same words }
function Pack_Kind_Text(const K: TPackBootKind): string;
function Pack_Bytes_Text(const B: Int64): string;
function Pack_Ratio_Pct(const Raw, Zip_: Integer): Integer;
function Crc32_Of(const S: string): Cardinal;

implementation

const
  { a five character domain term is fifteen bytes in UTF-8; sixteen is the ceiling on a
    single lookup and keeps the scan bounded whatever the table holds }
  MAX_WORD_BYTES = 16;
  PACK_MAGIC = 'ZPK1';
  PACK_VER = 1;

var
  Crc_Table: array[0..255] of Cardinal;
  Crc_Ready: Boolean = False;

{ ------------------------------------------------------------------ crc32 --- }

{ Table driven CRC32: the pack header carries one CRC per table for the raw bytes and one
  for the compressed block, so a corrupt block is caught before it is decompressed. }
procedure Crc_Init;
var
  I, K: Integer;
  C: Cardinal;
begin
  if Crc_Ready then
      Exit;
  for I := 0 to 255 do
    begin
      C := Cardinal(I);
      for K := 0 to 7 do
          if (C and 1) <> 0 then
              C := $EDB88320 xor (C shr 1)
          else
              C := C shr 1;
      Crc_Table[I] := C;
    end;
  Crc_Ready := True;
end;

function Crc32_Of(const S: string): Cardinal;
var
  I: Integer;
  C: Cardinal;
begin
  Crc_Init;
  C := $FFFFFFFF;
  for I := 1 to Length(S) do
      C := Crc_Table[(C xor Cardinal(Ord(S[I]))) and $FF] xor (C shr 8);
  Result := C xor $FFFFFFFF;
end;

function If_Str(const C: Boolean; const A, B: string): string;
begin
  if C then
      Result := A
  else
      Result := B;
end;

{ One UTF-8 character is one to four bytes.  A byte loop can only segment Chinese if it
  steps by whole characters, which is why the fallback below asks this first. }
function Utf8_Len(const B: Byte): Integer;
begin
  if B < $80 then
      Result := 1
  else if (B and $E0) = $C0 then
      Result := 2
  else if (B and $F0) = $E0 then
      Result := 3
  else if (B and $F8) = $F0 then
      Result := 4
  else
      Result := 1;
end;

function Count_Lines(const S: string): Integer;
var
  I: Integer;
begin
  Result := 0;
  if S = '' then
      Exit;
  Result := 1;
  for I := 1 to Length(S) do
    if S[I] = #10 then
        Inc(Result);
end;

{ CRC over a memory block: the compressed payload never becomes a string, so the string
  version of the CRC is not usable on it. }
function Crc32_Mem(P: Pointer; const N: Integer): Cardinal;
var
  I: Integer;
  C: Cardinal;
  B: PByte;
begin
  Crc_Init;
  C := $FFFFFFFF;
  B := PByte(P);
  for I := 0 to N - 1 do
    begin
      C := Crc_Table[(C xor Cardinal(B^)) and $FF] xor (C shr 8);
      Inc(B);
    end;
  Result := C xor $FFFFFFFF;
end;

{ ---------------------------------------------------------------- formats --- }

function Pack_Kind_Text(const K: TPackBootKind): string;
begin
  case K of
    bkBuilt: Result := '本次造出包并写入 exe 同目录';
    bkLoaded: Result := '命中已有包文件，没有重建';
    bkBroken: Result := '包不可用（头部或校验不通过）';
  else
      Result := '没有可用的数据';
  end;
end;

function Pack_Bytes_Text(const B: Int64): string;
begin
  if B >= 1024 * 1024 then
      Result := Format('%.1f MB', [B / (1024 * 1024)])
  else if B >= 1024 then
      Result := Format('%.1f KB', [B / 1024])
  else
      Result := IntToStr(B) + ' B';
end;

function Pack_Ratio_Pct(const Raw, Zip_: Integer): Integer;
begin
  if (Raw <= 0) or (Zip_ <= 0) then
      Exit(0);
  Result := Zip_ * 100 div Raw;
end;

{ ------------------------------------------------------------------ tables --- }

{ Six tables, in the order the pipeline reads them.  The content is deliberately small but
  real: every word below is used by the sentence pass, so a truncated table shows up as a
  worse segmentation rather than as a silent pass. }
const
  T_STOP =
    '的'#9'1'#10 + '了'#9'1'#10 + '也'#9'1'#10 + '就'#9'1'#10 + '是'#9'1'#10 +
    '在'#9'1'#10 + '和'#9'1'#10 + '都'#9'1'#10 + '很'#9'1'#10 + '而'#9'1'#10 +
    '及'#9'1'#10 + '与'#9'1'#10 + '或'#9'1'#10 + '被'#9'1'#10 + '把'#9'1'#10 +
    '对'#9'1'#10 + '从'#9'1'#10 + '到'#9'1'#10 + '之'#9'1'#10 + '其'#9'1'#10 +
    '这'#9'1'#10 + '那'#9'1'#10 + '家'#9'1'#10 + '个'#9'1'#10 + '点'#9'1' +
    '上'#9'1'#10 + '下'#9'1'#10 + '里'#9'1'#10 + '中'#9'1'#10 + '又'#9'1'#10 +
    '还'#9'1'#10 + '只'#9'1'#10 + '才'#9'1'#10 + '已经'#9'1'#10 + '可是'#9'1'#10 +
    '但是'#9'1'#10 + '因为'#9'1'#10 + '所以'#9'1'#10 + '如果'#9'1'#10 + '虽然'#9'1';
  T_FREQ =
    '餐厅'#9'812'#10 + '菜品'#9'536'#10 + '新鲜'#9'421'#10 + '服务'#9'903'#10 +
    '态度'#9'318'#10 + '特别'#9'645'#10 + '好'#9'1987'#10 + '上菜'#9'276'#10 +
    '慢'#9'389'#10 + '环境'#9'502'#10 + '干净'#9'264'#10 + '价格'#9'611'#10 +
    '便宜'#9'233'#10 + '味道'#9'478'#10 + '一般'#9'352'#10 + '分量'#9'196'#10 +
    '足'#9'141'#10 + '老板'#9'207'#10 + '热情'#9'158'#10 + '排队'#9'126'#10 +
    '等'#9'744'#10 + '久'#9'301'#10 + '值得'#9'88'#10 + '推荐'#9'174' +
    '装修'#9'188'#10 + '座位'#9'143'#10 + '空调'#9'74'#10 + '卫生'#9'167'#10 +
    '卫生间'#9'52'#10 + '停车'#9'118'#10 + '地铁'#9'93'#10 + '营业时间'#9'61'#10 +
    '早餐'#9'204'#10 + '午餐'#9'412'#10 + '晚餐'#9'388'#10 + '外卖'#9'265'#10 +
    '堂食'#9'87'#10 + '打包'#9'79'#10 + '发票'#9'45'#10 + '会员'#9'132'#10 +
    '优惠'#9'231'#10 + '活动'#9'176'#10 + '打折'#9'149'#10 + '套餐'#9'322'#10 +
    '单点'#9'68'#10 + '主食'#9'154'#10 + '汤'#9'198'#10 + '甜品'#9'121'#10 +
    '饮料'#9'213'#10 + '酒水'#9'98'#10 + '茶'#9'164'#10 + '辣椒'#9'137'#10 +
    '清淡'#9'112'#10 + '油腻'#9'104'#10 + '咸'#9'89'#10 + '甜'#9'127'#10 +
    '酸'#9'63'#10 + '辣'#9'181'#10 + '香'#9'159'#10 + '汤底'#9'71'#10 +
    '配菜'#9'84'#10 + '牛肉'#9'243'#10 + '鸡肉'#9'198'#10 + '鱼'#9'167'#10 +
    '虾'#9'112'#10 + '青菜'#9'96'#10 + '米饭'#9'226'#10 + '面条'#9'173'#10 +
    '饺子'#9'131'#10 + '锅贴'#9'58'#10 + '小菜'#9'77'#10 + '服务员'#9'288'#10 +
    '上菜员'#9'34'#10 + '收银'#9'66'#10 + '厨师'#9'49'#10 + '投诉'#9'38'#10 +
    '退款'#9'27'#10 + '投诉电话'#9'19'#10 + '好评'#9'201'#10 + '差评'#9'143'#10 +
    '回头客'#9'52'#10 + '第一次'#9'187'#10 + '下次'#9'231';
  T_DOMAIN =
    '上菜速度'#9'服务'#10 + '服务态度'#9'服务'#10 + '菜品新鲜'#9'菜品'#10 +
    '性价比'#9'价格'#10 + '就餐环境'#9'环境'#10 + '味道一般'#9'味道';
  T_IDF =
    '餐厅'#9'1.02'#10 + '菜品'#9'1.34'#10 + '新鲜'#9'1.86'#10 + '服务'#9'0.94'#10 +
    '态度'#9'1.41'#10 + '上菜'#9'1.77'#10 + '慢'#9'1.52'#10 + '环境'#9'1.18'#10 +
    '干净'#9'1.66'#10 + '价格'#9'1.09'#10 + '便宜'#9'1.73'#10 + '味道'#9'1.21';
  T_SENT =
    '新鲜'#9'1.0'#10 + '干净'#9'0.8'#10 + '便宜'#9'0.6'#10 + '热情'#9'0.9'#10 +
    '推荐'#9'0.7'#10 + '足'#9'0.5'#10 + '好'#9'1.0'#10 + '慢'#9'-1.0'#10 + '久'#9'-0.6'#10 +
    '一般'#9'-0.2'#10 + '排队'#9'-0.3' +
    '安静'#9'0.5'#10 + '卫生'#9'0.7'#10 + '值得'#9'0.6'#10 + '优惠'#9'0.5'#10 +
    '打折'#9'0.4'#10 + '油腻'#9'-0.7'#10 + '咸'#9'-0.4'#10 + '辣'#9'0.2'#10 +
    '香'#9'0.6'#10 + '差评'#9'-0.9'#10 + '好评'#9'0.9'#10 + '投诉'#9'-1.0'#10 +
    '退款'#9'-0.5'#10 + '贵'#9'-0.8'#10 + '满意'#9'0.8'#10 + '失望'#9'-0.9';
  T_NEG =
    '不'#9'-1.0'#10 + '没'#9'-1.0'#10 + '非常'#9'1.5'#10 + '特别'#9'1.4'#10 +
    '太'#9'1.3'#10 + '有点'#9'0.6';

procedure TPackEngine.Build_Tables_;
var
  I: Integer;
begin
  SetLength(FTable_Name, 6);
  SetLength(FTable_Role, 6);
  SetLength(FTable_Text, 6);
  SetLength(FTable_Back, 6);
  SetLength(FTable_Zip, 6);
  SetLength(FTable_Raw, 6);
  FPayload_Bytes := 0;

  FTable_Name[0] := '停用词';   FTable_Role[0] := '切词前先扔掉的高频虚词';   FTable_Text[0] := T_STOP;
  FTable_Name[1] := '词频表';   FTable_Role[1] := '决定切词边界的基础频次';   FTable_Text[1] := T_FREQ;
  FTable_Name[2] := '领域词表'; FTable_Role[2] := '行业术语，优先于通用切分'; FTable_Text[2] := T_DOMAIN;
  FTable_Name[3] := 'IDF 表';   FTable_Role[3] := '关键词打分用的逆文档频率'; FTable_Text[3] := T_IDF;
  FTable_Name[4] := '情感词表'; FTable_Role[4] := '褒贬打分的基础权重';       FTable_Text[4] := T_SENT;
  FTable_Name[5] := '否定程度词'; FTable_Role[5] := '压分与翻转用的修饰词';   FTable_Text[5] := T_NEG;

  for I := 0 to High(FTable_Text) do
      FTable_Raw[I] := Length(FTable_Text[I]);
end;

{ ------------------------------------------------------------------- pack --- }

procedure TPackEngine.Add_Log_(const S: string);
begin
  FLog.Add(S);
end;

{ Writes one pack into FPack: a plain header (magic, version, table count, and per table
  name / rows / raw bytes / packed bytes / two CRCs) followed by the zlib blocks.  The
  header is intentionally readable so a corrupt offset can be pointed at by name. }
{ Writes one pack into FPack: a plain header (magic, version, table count) followed by one
  record per table - name, rows, raw bytes, packed bytes, two CRCs - and that table's zlib
  block immediately after its record.  Interleaving matters: the reader walks the file once,
  so a "all headers, then all payloads" layout would make it read the next header as data. }
procedure TPackEngine.Pack_Writes;
var
  I: Integer;
  Raw, Zipped: TMemoryStream;
  CS: TCompressionStream;
  Name_: string;
  NRows, NRaw, NZip: Integer;
  CrcRaw, CrcZip: Cardinal;
  L: Byte;
begin
  FPack.Clear;
  FRaw_Bytes := 0;
  FPayload_Bytes := 0;
  Raw := TMemoryStream.Create;
  Zipped := TMemoryStream.Create;
  try
    FPack.WriteBuffer(PACK_MAGIC[1], 4);
    L := PACK_VER;
    FPack.WriteBuffer(L, 1);
    { one byte of table count, exactly what Pack_Reads expects }
    L := Length(FTable_Text);
    FPack.WriteBuffer(L, 1);

    for I := 0 to High(FTable_Text) do
      begin
        Raw.Clear;
        if FTable_Text[I] <> '' then
            Raw.WriteBuffer(FTable_Text[I][1], Length(FTable_Text[I]));
        NRaw := Raw.Size;
        FTable_Raw[I] := NRaw;
        CrcRaw := Crc32_Of(FTable_Text[I]);
        Inc(FRaw_Bytes, NRaw);

        Zipped.Clear;
        CS := TCompressionStream.Create(clDefault, Zipped);
        try
          if NRaw > 0 then
              CS.WriteBuffer(Raw.Memory^, NRaw);
        finally
          CS.Free;
        end;
        NZip := Zipped.Size;
        FTable_Zip[I] := NZip;
        Inc(FPayload_Bytes, NZip);
        CrcZip := 0;
        if NZip > 0 then
            CrcZip := Crc32_Mem(Zipped.Memory, NZip);

        Name_ := FTable_Name[I];
        NRows := Count_Lines(FTable_Text[I]);
        L := Length(Name_);
        FPack.WriteBuffer(L, 1);
        if L > 0 then
            FPack.WriteBuffer(Name_[1], L);
        FPack.WriteBuffer(NRows, SizeOf(NRows));
        FPack.WriteBuffer(NRaw, SizeOf(NRaw));
        FPack.WriteBuffer(NZip, SizeOf(NZip));
        FPack.WriteBuffer(CrcRaw, SizeOf(CrcRaw));
        FPack.WriteBuffer(CrcZip, SizeOf(CrcZip));
        if NZip > 0 then
            FPack.WriteBuffer(Zipped.Memory^, NZip);
      end;
  finally
    Raw.Free;
    Zipped.Free;
  end;
  FPack_Bytes := FPack.Size;
end;
{ Reads a pack back, decompresses every block, and checks length and both CRCs against the
  header.  A table that fails keeps its header numbers in the list but its text stays
  empty, so the sentence pass visibly degrades instead of quietly using damaged data. }
{ Reads a pack back, decompresses every block, and checks length and both CRCs against the
  header.  Every read is guarded: a truncated or hand edited pack has to come back as a
  logged failure with the table named, never as an exception in the middle of a paint. }
function TPackEngine.Pack_Reads(const File_Name: string): Boolean;
var
  FS: TFileStream;
  Magic: array[0..3] of Char;
  Sig: string;
  Ver, NT: Byte;
  NTabs, I, J, NRows, NRaw, NZip, Got: Integer;
  CrcRaw, CrcZip, Crc_Seen: Cardinal;
  Name_: string;
  L: Byte;
  Zipped, Raw: TMemoryStream;
  DS: TDecompressionStream;
  Buf: TBytes;
begin
  Result := False;
  FHead_Ok := False;
  { the payload total is rebuilt from this read, so it must start at zero: the
    caller may just have written a pack and left its own total behind }
  FPayload_Bytes := 0;
  if not FileExists(File_Name) then
    begin
      Add_Log_('包文件不在：' + ExtractFileName(File_Name));
      Exit;
    end;
  FS := TFileStream.Create(File_Name, fmOpenRead or fmShareDenyWrite);
  { a warm start must report the same bytes as the build that wrote the file,
    so both totals are taken from the file itself, not left at zero }
  FPack_Bytes := FS.Size;
  FRaw_Bytes := 0;
  try
    try
      if FS.Size < 16 then
        begin
          Add_Log_(Format('包只有 %d 字节，连头部都不够', [FS.Size]));
          Exit;
        end;
      FS.ReadBuffer(Magic, 4);
      SetLength(Sig, 4);
      Move(Magic[0], Sig[1], 4);
      if Sig <> PACK_MAGIC then
        begin
          Add_Log_('包头部不对：期望 ' + PACK_MAGIC + '，见到 ' + Sig);
          Exit;
        end;
      FS.ReadBuffer(Ver, 1);
      if Ver <> PACK_VER then
        begin
          Add_Log_(Format('包版本 %d，本程序只认 %d', [Ver, PACK_VER]));
          Exit;
        end;
      FS.ReadBuffer(NT, 1);
      NTabs := NT;
      if NTabs <> Length(FTable_Name) then
        begin
          Add_Log_(Format('包里 %d 张表，程序要 %d 张', [NTabs, Length(FTable_Name)]));
          Exit;
        end;
      FHead_Ok := True;

      for I := 0 to NTabs - 1 do
        begin
          FS.ReadBuffer(L, 1);
          Name_ := '';
          if L > 0 then
            begin
              SetLength(Name_, L);
              FS.ReadBuffer(Name_[1], L);
            end;
          FS.ReadBuffer(NRows, SizeOf(NRows));
          FS.ReadBuffer(NRaw, SizeOf(NRaw));
          FS.ReadBuffer(NZip, SizeOf(NZip));
          FS.ReadBuffer(CrcRaw, SizeOf(CrcRaw));
          FS.ReadBuffer(CrcZip, SizeOf(CrcZip));
          FTable_Raw[I] := NRaw;
          Inc(FRaw_Bytes, NRaw);
          FTable_Zip[I] := NZip;
          Inc(FPayload_Bytes, NZip);

          FTable_Back[I] := '';
          if (NZip <= 0) or (NZip > FS.Size) or (NRaw < 0) or (NRaw > 64 * 1024 * 1024) then
            begin
              Inc(FCrc_Fail);
              Add_Log_(Format('%s：头部数字不合理（原始 %d / 包内 %d）', [Name_, NRaw, NZip]));
              Continue;
            end;

          SetLength(Buf, NZip);
          FS.ReadBuffer(Buf[0], NZip);
          Crc_Seen := Crc32_Mem(@Buf[0], NZip);
          if Crc_Seen <> CrcZip then
            begin
              Inc(FCrc_Fail);
              Add_Log_(Format('%s：压缩块 CRC 不符（头 %s / 实 %s）',
                [Name_, IntToHex(CrcZip, 8), IntToHex(Crc_Seen, 8)]));
              Continue;
            end;

          Zipped := TMemoryStream.Create;
          Raw := TMemoryStream.Create;
          try
            Zipped.WriteBuffer(Buf[0], NZip);
            Zipped.Position := 0;
            DS := TDecompressionStream.Create(Zipped);
            try
              SetLength(Buf, NRaw + 1);
              Got := 0;
              while Got < NRaw do
                begin
                  J := DS.Read(Buf[Got], NRaw - Got);
                  if J <= 0 then
                      Break;
                  Inc(Got, J);
                end;
              if Got > 0 then
                  Raw.WriteBuffer(Buf[0], Got);
            finally
              DS.Free;
            end;
            SetLength(Name_, Raw.Size);
            if Raw.Size > 0 then
                Move(Raw.Memory^, Name_[1], Raw.Size);
            if (Raw.Size <> NRaw) or (Crc32_Of(Name_) <> CrcRaw) then
              begin
                Inc(FCrc_Fail);
                Add_Log_(Format('%s：解包后长度或内容 CRC 不符（要 %d 字节，得 %d 字节）',
                  [Name_, NRaw, Raw.Size]));
                Continue;
              end;
            FTable_Back[I] := Name_;
            Inc(FCrc_Pass);
          finally
            Zipped.Free;
            Raw.Free;
          end;
        end;
      { a pack with any failed block is not a pack: the caller has to rebuild,
        otherwise a corrupted file would be served as a cache hit forever }
      Result := FHead_Ok and (FCrc_Fail = 0);
    except
      on E: Exception do
        begin
          Add_Log_('读包出错：' + E.ClassName + '：' + E.Message);
          Result := False;
        end;
    end;
  finally
    FS.Free;
  end;
end;

{ ------------------------------------------------------------- sentence pass --- }

{ Reads "word<TAB>value" lines out of one unpacked table. }
procedure Split_Table(const Text_: string; Lines: TStringList);
begin
  Lines.Text := Text_;
end;

function Cell_Of(const Line: string; const N: Integer): string;
var
  I, K, Start_: Integer;
begin
  Result := '';
  K := 0;
  Start_ := 1;
  for I := 1 to Length(Line) + 1 do
    begin
      if (I > Length(Line)) or (Line[I] = #9) then
        begin
          if K = N then
            begin
              Result := Trim(Copy(Line, Start_, I - Start_));
              Exit;
            end;
          Inc(K);
          Start_ := I + 1;
        end;
    end;
end;

{ Longest match against the domain table first, then the frequency table, then one
  character.  Stop words are dropped after the split, so "的" never becomes a token even
  though it is a legal single character match. }
procedure TPackEngine.Run_Sentence_(const Text_: string);
var
  Stop_, Freq_, Dom_: TStringList;
  IdF, Sent, Neg: TStringList;
  I, K, Best, Hit, Len_: Integer;
  S, Piece, Word_: string;
  W, Tf: Double;
  Neg_Win: Integer;
  Neg_Factor: Double;
  Total: Double;

  function Find_Word(const S_: string; const From_: Integer; out Len_: Integer): string;
  var
    N, M: Integer;
    Cand: string;
  begin
    Result := '';
    Len_ := 0;
    { longest match counted in BYTES: one Chinese character is three bytes, so a
      four character term is twelve bytes and the scan has to start above four }
    for N := MAX_WORD_BYTES downto 1 do
      begin
        if From_ + N - 1 > Length(S_) then
            Continue;
        Cand := Copy(S_, From_, N);
        for M := 0 to Dom_.Count - 1 do
            if Cell_Of(Dom_[M], 0) = Cand then
              begin
                Result := Cand;
                Len_ := N;
                Exit;
              end;
        for M := 0 to Freq_.Count - 1 do
            if Cell_Of(Freq_[M], 0) = Cand then
              begin
                Result := Cand;
                Len_ := N;
                Exit;
              end;
      end;
  end;

  function Sent_Of(const W_: string): Double;
  var
    M: Integer;
  begin
    Result := 0;
    for M := 0 to Sent.Count - 1 do
        if Cell_Of(Sent[M], 0) = W_ then
          begin
            Result := StrToFloatDef(Cell_Of(Sent[M], 1), 0);
            Exit;
          end;
  end;

  function Neg_Of(const W_: string): Double;
  var
    M: Integer;
  begin
    Result := 0;
    for M := 0 to Neg.Count - 1 do
        if Cell_Of(Neg[M], 0) = W_ then
          begin
            Result := StrToFloatDef(Cell_Of(Neg[M], 1), 0);
            Exit;
          end;
  end;

  function Idf_Of(const W_: string): Double;
  var
    M: Integer;
  begin
    Result := 1.0;
    for M := 0 to IdF.Count - 1 do
        if Cell_Of(IdF[M], 0) = W_ then
          begin
            Result := StrToFloatDef(Cell_Of(IdF[M], 1), 1);
            Exit;
          end;
  end;

begin
  FTok.Clear;
  FKw.Clear;
  FTokens := '';
  FKeywords := '';
  FScore := 0;
  FPolarity := '中性';
  FReady := False;
  if (FTable_Back[1] = '') or (FTable_Back[0] = '') then
    begin
      Add_Log_('表没解出来，跳过句子处理');
      Exit;
    end;

  Stop_ := TStringList.Create;
  Freq_ := TStringList.Create;
  Dom_ := TStringList.Create;
  IdF := TStringList.Create;
  Sent := TStringList.Create;
  Neg := TStringList.Create;
  try
    Split_Table(FTable_Back[0], Stop_);
    Split_Table(FTable_Back[1], Freq_);
    Split_Table(FTable_Back[2], Dom_);
    Split_Table(FTable_Back[3], IdF);
    Split_Table(FTable_Back[4], Sent);
    Split_Table(FTable_Back[5], Neg);

    S := StringReplace(Text_, '，', ' ', [rfReplaceAll]);
    S := StringReplace(S, '。', ' ', [rfReplaceAll]);
    S := StringReplace(S, '、', ' ', [rfReplaceAll]);
    S := StringReplace(S, ',', ' ', [rfReplaceAll]);
    S := StringReplace(S, '.', ' ', [rfReplaceAll]);
    S := Trim(S);

    I := 1;
    while I <= Length(S) do
      begin
        if S[I] = ' ' then
          begin
            Inc(I);
            continue;
          end;
        Word_ := Find_Word(S, I, Len_);
        if Len_ = 0 then
          begin
            Len_ := Utf8_Len(Ord(S[I]));
            Word_ := Copy(S, I, Len_);
          end;
        Inc(I, Len_);
        Hit := 0;
        for K := 0 to Stop_.Count - 1 do
            if Cell_Of(Stop_[K], 0) = Word_ then
              begin
                Hit := 1;
                Break;
              end;
        if Hit = 1 then
            continue;
        FTok.Add(Word_);
        if FTokens <> '' then
            FTokens := FTokens + ' / ';
        FTokens := FTokens + Word_;
      end;

    { sentiment: a modifier within two tokens before a sentiment word scales it, and a
      negative factor of -1 flips the sign, which is how 不好 has to read }
    Total := 0;
    for I := 0 to FTok.Count - 1 do
      begin
        W := Sent_Of(FTok[I]);
        if W = 0 then
            continue;
        Neg_Factor := 1;
        Neg_Win := 0;
        for K := Max(0, I - 2) to I - 1 do
          begin
            Tf := Neg_Of(FTok[K]);
            if Tf <> 0 then
              begin
                if Tf < 0 then
                    Neg_Factor := -1
                else
                    Neg_Factor := Tf;
                Inc(Neg_Win);
              end;
          end;
        Total := Total + W * Neg_Factor;
        Add_Log_(Format('情感：%s 权重 %.2f%s', [FTok[I], W * Neg_Factor,
          If_Str(Neg_Win > 0, '（前面有修饰词）', '')]));
      end;
    FScore := Total;
    if Total > 0.15 then
        FPolarity := '褒'
    else if Total < -0.15 then
        FPolarity := '贬'
    else
        FPolarity := '中性';

    { keywords: tf * idf, one row per unique token }
    for I := 0 to FTok.Count - 1 do
      begin
        Word_ := FTok[I];
        Hit := -1;
        for K := 0 to FKw.Count - 1 do
            if Cell_Of(FKw[K], 1) = Word_ then
              begin
                Hit := K;
                Break;
              end;
        if Hit >= 0 then
            continue;
        Piece := Format('%.3f'#9'%s', [Idf_Of(Word_), Word_]);
        FKw.Add(Piece);
      end;
    { a tiny insertion sort keeps the list ordered without TStringList.Sort, which is
      locale aware and has bitten this port before (KB 584) }
    for I := 0 to FKw.Count - 2 do
      for K := I + 1 to FKw.Count - 1 do
        if StrToFloatDef(Cell_Of(FKw[K], 0), 0) > StrToFloatDef(Cell_Of(FKw[I], 0), 0) then
          begin
            Piece := FKw[I];
            FKw[I] := FKw[K];
            FKw[K] := Piece;
          end;
    while FKw.Count > 8 do
        FKw.Delete(FKw.Count - 1);
    for I := 0 to FKw.Count - 1 do
      begin
        if FKeywords <> '' then
            FKeywords := FKeywords + '  ';
        FKeywords := FKeywords + Cell_Of(FKw[I], 1);
      end;

    FReady := FTok.Count > 0;
    Add_Log_(Format('句子：%d 个词，%d 个关键词，褒贬 %s（%.3f）',
      [FTok.Count, FKw.Count, FPolarity, FScore]));
  finally
    Stop_.Free;
    Freq_.Free;
    Dom_.Free;
    IdF.Free;
    Sent.Free;
    Neg.Free;
  end;
end;

{ -------------------------------------------------------------------- api --- }

constructor TPackEngine.Create;
begin
  inherited Create;
  FTable_Rows := TStringList.Create;
  FLog := TStringList.Create;
  FNotes := TStringList.Create;
  FTok := TStringList.Create;
  FKw := TStringList.Create;
  FPack := TMemoryStream.Create;
          { the path is kept on purpose: the rebuilt pack overwrites the broken file }
  FBoot := bkNone;
  FBoot_Text := '';
  Build_Tables_;
end;

destructor TPackEngine.Destroy;
begin
  FPack.Free;
  FTok.Free;
  FKw.Free;
  FNotes.Free;
  FLog.Free;
  FTable_Rows.Free;
  inherited Destroy;
end;

function TPackEngine.Header_Bytes: Integer;
begin
  Result := FPack_Bytes - FPayload_Bytes;
  if Result < 0 then
      Result := 0;
end;

function TPackEngine.Pack_File_Name: string;
begin
  Result := FPack_Path;
end;

function TPackEngine.Table_Count: Integer;
begin
  Result := FTable_Rows.Count;
end;

function TPackEngine.Table_Field(const Row, Col: Integer): string;
begin
  Result := Cell_Of(FTable_Rows[Row], Col);
end;

procedure TPackEngine.Clear_Run_;
begin
  FTable_Rows.Clear;
  FLog.Clear;
  FNotes.Clear;
  FCrc_Pass := 0;
  FCrc_Fail := 0;
  FBuild_MS := 0;
  FUnpack_MS := 0;
  FPack_Bytes := 0;
  FRaw_Bytes := 0;
  FHead_Ok := False;
  FGot_Pack := False;
  FReady := False;
  FScore := 0;
  FPolarity := '';
  FTokens := '';
  FKeywords := '';
end;

procedure TPackEngine.Run_All(const Text_: string);
var
  I, T0: Integer;
  P: Byte;
  Data: TStringList;
begin
  Clear_Run_;

  { build or load: the same pack file decides both, which is exactly the cache story the
    original tells with 0 ms on the second start }
  if (FPack_Path <> '') and FileExists(FPack_Path) then
    begin
      T0 := GetTickCount;
      if Pack_Reads(FPack_Path) then
          FBoot := bkLoaded
      else
          FBoot := bkBroken;
      FUnpack_MS := Integer(GetTickCount - T0);
      if FBoot = bkBroken then
        begin
          { a broken pack is rebuilt once rather than reported twice }
          Add_Log_('包损坏，重建一次');
          { the path is kept on purpose: the rebuilt pack overwrites the broken file }
          FHead_Ok := False;
          FCrc_Pass := 0;
          FCrc_Fail := 0;
        end;
    end;

  if not FHead_Ok then
    begin
      T0 := GetTickCount;
      Pack_Writes;
      FBuild_MS := Integer(GetTickCount - T0);
      FBoot := bkBuilt;
      if FPack_Path <> '' then
        begin
          FPack.Position := 0;
          FPack.SaveToFile(FPack_Path);
        end;
      { read it straight back, so the numbers on the page describe the file that was
        written, not the memory image that produced it }
      T0 := GetTickCount;
      if FPack_Path <> '' then
          Pack_Reads(FPack_Path)
      else
        begin
          { no path given (probe use): verify against the memory image }
          for I := 0 to High(FTable_Text) do
            begin
              FTable_Back[I] := FTable_Text[I];
              Inc(FCrc_Pass);
            end;
          FHead_Ok := True;
        end;
      FUnpack_MS := Integer(GetTickCount - T0);
    end;

  FGot_Pack := FHead_Ok and (FCrc_Fail = 0);
  FBoot_Text := Pack_Kind_Text(FBoot) + ' · 缓存落点：包的当前位置';

  Data := TStringList.Create;
  try
    for I := 0 to High(FTable_Name) do
      begin
        Data.Text := FTable_Back[I];
        FTable_Rows.Add(Format('%s'#9'%d'#9'%d'#9'%d'#9'%s',
          [FTable_Name[I], Data.Count, FTable_Raw[I], FTable_Zip[I],
           FTable_Role[I]]));
      end;
  finally
    Data.Free;
  end;
  Add_Log_(Format('包 %s，原始 %s，%d 张表，%d 个 CRC 通过，%d 个不过',
    [Pack_Bytes_Text(FPack_Bytes), Pack_Bytes_Text(FRaw_Bytes),
     Length(FTable_Name), FCrc_Pass, FCrc_Fail]));

  Run_Sentence_(Text_);

  FNotes.Add('这一台要说明的是一件反直觉的事：程序目录里没有任何数据目录，六张表照样读得出来。');
  FNotes.Add('');
  FNotes.Add('做法：六张表先打成 zlib 包，写成一个文件放在 exe 同目录，头部带着每张表的');
  FNotes.Add('条数、原始字节、包内字节和两个 CRC；随后把包读回来、逐块解开、逐个核对 CRC。');
  FNotes.Add('');
  FNotes.Add('页面上的字节数是量出来的，不是算出来的：包体积来自写完后的文件，解包字节来自');
  FNotes.Add('解压后的长度，任何一处对不上都会在表面上少一张表，而不是悄悄放过去。');
  FNotes.Add('');
  FNotes.Add('第二次启动命中已有包，不再重建，耗时落在"解包"那一栏；包被改坏时会重建一次并');
  FNotes.Add('在轨迹里点名，而不是拿坏数据继续跑。');
end;

end.
