{ ****************************************************************************** }
{ * GBK media Data                                                             * }
{ *                                                                            * }
{ * Container policy (see Z.NLP.Tables for the typed family):                  * }
{ *                                                                            * }
{ * The dictionaries below -- CharDict, PYDict, S2TDict, WordPartDict,         * }
{ * bigKeyDict, bigWordDict, the emotion and replace tables -- are the          * }
{ * in memory image of the *.BuildIn databases, and every one of them is a      * }
{ * published field that other units read directly.  Their types (THashString-  * }
{ * List, THashTextEngine, THashList) therefore stay as they are: they are the  * }
{ * serialisation format, not a private detail.  Converting them to the typed  * }
{ * templates of Z.HashList.Templet would silently change the on disk layout for * }
{ * every project that already ships a .BuildIn file.                           * }
{ *                                                                            * }
{ * Where a typed container does belong is the data a unit derives for itself;  * }
{ * that is where Z.NLP.* uses TNLP_CountMap / TNLP_WeightMap etc.  (Z.GBKBig  * }
{ * now offers both a typed and a legacy entry point for exactly this reason.)  * }
{ *                                                                            * }
{ * Sizing note: THashList fixes its bucket count at creation and never         * }
{ * rehashes, so the hashSiz argument of GetGBKHashDict / GetGBKHashStringDict  * }
{ * must already match the population of the database.  bigWordDict is created   * }
{ * with 200*10000 buckets for 767,904 words; a table created with the default  * }
{ * 64 buckets would degrade every lookup into a chain walk.                   * }
{ ****************************************************************************** }
unit Z.GBKMediaCenter;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}

interface

uses Z.Status, Z.Core, Z.PascalStrings, Z.UPascalStrings,
  Z.MemoryStream, Z.ListEngine, Z.TextDataEngine, Z.UnicodeMixedLib,
  Z.ZDB.ObjectData_LIB, Z.ZDB, Z.ZDB.ItemStream_LIB;

type
  TDictStyle = (dsChar, dsPY, dsS2T, dsT2HK, dsT2S, dsT2TW,
    dsWordPart,
    dsWillVec,
    dsWordVec,
    dsBadEmotion, dsBadRep, dsGoodEmotion, dsGoodRep,
    dsBigKey, dsBigWord
    );

const
  cDictName: array [TDictStyle] of string = (
    ('KEY-CHARACTER'),
    ('KEY-PY'),
    ('KEY-S2T'),
    ('KEY-T2HONGKONG'),
    ('KEY-T2S'),
    ('KEY-T2TW'),
    ('INI-WORDPART'),
    ('INI-WILL'),
    ('INI-VEC'),
    ('TEXT-BADEMOTION'),
    ('TEXT-DSBADREP'),
    ('TEXT-DSGOODEMOTION'),
    ('TEXT-DSGOODREP'),
    ('BIG-KEY'),
    ('BIG-TEXT'));

procedure WaitGBKMediaInit;
function GBKIsBusy: Boolean;
function LoadAndMergeDict(const ROOT_: TPascalString): NativeInt; overload;
function LoadAndMergeDict(const DBEng_: TObjectDataManager): NativeInt; overload;
procedure InitEmptyDBFile(const dbFile: TPascalString);
function InitEmptyDBStream: TMS64;

function MergeTo(data: THashStringList; DestDict: TDictStyle): Integer; overload;
function MergeTo(data: THashTextEngine; DestDict: TDictStyle): Integer; overload;
function MergeTo(data: THashList; DestDict: TDictStyle): Integer; overload;

function GBKStorePath(const ROOT_: TPascalString; const dict_: TDictStyle): TPascalString;
function GBKDBStorePath(const ROOT_: TPascalString; const dict_: TDictStyle): TPascalString;

function LoadDBPath(const dbEng: TObjectDataManager; const Path_, fileFilter: TPascalString; const mergeTo_: THashStringList): NativeInt; overload;
function LoadDBPath(const dbEng: TObjectDataManager; const Path_, fileFilter: TPascalString; const mergeTo_: THashList): NativeInt; overload;
function LoadDBPath(const dbEng: TObjectDataManager; const Path_, fileFilter: TPascalString; const mergeTo_: THashTextEngine): NativeInt; overload;
function LoadPath(const Path_, fileFilter: TPascalString; const mergeTo_: THashStringList): NativeInt; overload;
function LoadPath(const Path_, fileFilter: TPascalString; const mergeTo_: THashList): NativeInt; overload;
function LoadPath(const Path_, fileFilter: TPascalString; const mergeTo_: THashTextEngine): NativeInt; overload;

var
  // GBK base dict
  CharDict, PYDict, S2TDict, T2HKDict, T2SDict, T2TWDict: THashStringList;

  // word part
  WordPartDict: THashTextEngine;
  // will vec
  WillVecDict: THashTextEngine;
  // word vec
  WordVecDict: THashTextEngine;

  // bad emotion and rep dict
  BadEmotionDict, BadRepDict: THashList;
  // good emotion and rep dict
  GoodEmotionDict, GoodRepDict: THashList;

  // big key
  bigKeyDict: THashStringList;

  // big word
  bigWordDict: THashList;

implementation

uses Types, SysUtils;

{$IFDEF FPC}
// See the note in Z.FastGBK: under FPC the Delphi .RES cannot be embedded by
// the compiler itself.  The build links a windres COFF object instead
// (gbk_res.obj), which carries a valid PE resource directory.
{$ELSE FPC}
{$RESOURCE GBK.RES}
{$ENDIF FPC}


var
  GBKMediaInited: TAtomBool;
  GBKProgressInfo: TAtomString;

const
  cAllDict = [dsChar, dsPY, dsS2T, dsT2HK, dsT2S, dsT2TW,
    dsWordPart,
    dsWillVec,
    dsWordVec,
    dsBadEmotion, dsBadRep, dsGoodEmotion, dsGoodRep,
    dsBigKey, dsBigWord];

function MergeTo(data: THashStringList; DestDict: TDictStyle): Integer;
begin
  Result := 0;
  case DestDict of
    dsChar: data.MergeTo(CharDict);
    dsPY: data.MergeTo(PYDict);
    dsS2T: data.MergeTo(S2TDict);
    dsT2HK: data.MergeTo(T2HKDict);
    dsT2S: data.MergeTo(T2SDict);
    dsT2TW: data.MergeTo(T2TWDict);
    dsBigKey: data.MergeTo(bigKeyDict);
  end;
end;

function MergeTo(data: THashTextEngine; DestDict: TDictStyle): Integer;
begin
  Result := 0;
  case DestDict of
    dsWordPart: WordPartDict.Merge(data);
    dsWillVec: WillVecDict.Merge(data);
    dsWordVec: WordVecDict.Merge(data);
  end;
end;

function MergeTo(data: THashList; DestDict: TDictStyle): Integer;
begin
  Result := 0;
  case DestDict of
    dsBadEmotion: data.MergeTo(BadEmotionDict);
    dsBadRep: data.MergeTo(BadRepDict);
    dsGoodEmotion: data.MergeTo(GoodEmotionDict);
    dsGoodRep: data.MergeTo(GoodRepDict);
    dsBigWord: data.MergeTo(bigWordDict);
  end;
end;

function GBKStorePath(const ROOT_: TPascalString; const dict_: TDictStyle): TPascalString;
begin
  Result := umlCombinePath(ROOT_, cDictName[dict_]);
end;

function GBKDBStorePath(const ROOT_: TPascalString; const dict_: TDictStyle): TPascalString;
begin
  Result := umlCombineUnixPath(ROOT_, cDictName[dict_]);
end;

function LoadDBPath(const dbEng: TObjectDataManager;
  const Path_, fileFilter: TPascalString; const mergeTo_: THashStringList): NativeInt;
var
  ori: NativeInt;
  rs: TItemRecursionSearch;
  itmHnd: TItemHandle;
  m64: TMS64;
begin
  Result := 0;
  if not dbEng.FieldExists(Path_) then
      exit;

  if dbEng.RecursionSearchFirst(Path_, '*', rs) then
    begin
      repeat
        if rs.ReturnHeader.ID = DB_Header_Item_ID then
          if umlMultipleMatch(fileFilter, rs.ReturnHeader.Name) then
            begin
              dbEng.ItemFastOpen(rs.ReturnHeader.CurrentHeader, itmHnd);
              m64 := TMS64.Create;
              dbEng.ItemReadToStream(itmHnd, m64);
              m64.Position := 0;

              // merge now
              ori := mergeTo_.Count;
              mergeTo_.LoadFromStream(m64);
              inc(Result, mergeTo_.Count - ori);

              disposeObject(m64);
              dbEng.ItemClose(itmHnd)
            end;
      until not dbEng.RecursionSearchNext(rs);
    end;
end;

function LoadDBPath(const dbEng: TObjectDataManager;
  const Path_, fileFilter: TPascalString; const mergeTo_: THashList): NativeInt;
var
  j: Integer;
  rs: TItemRecursionSearch;
  itmHnd: TItemHandle;
  m64: TMS64;
  lst: TListPascalString;
begin
  Result := 0;
  if not dbEng.FieldExists(Path_) then
      exit;

  if dbEng.RecursionSearchFirst(Path_, '*', rs) then
    begin
      repeat
        if rs.ReturnHeader.ID = DB_Header_Item_ID then
          if umlMultipleMatch(fileFilter, rs.ReturnHeader.Name) then
            begin
              dbEng.ItemFastOpen(rs.ReturnHeader.CurrentHeader, itmHnd);
              m64 := TMS64.Create;
              dbEng.ItemReadToStream(itmHnd, m64);
              m64.Position := 0;

              // merge now
              lst := TListPascalString.Create;
              lst.LoadFromStream(m64);
              for j := 0 to lst.Count - 1 do
                  mergeTo_.Add(lst[j], nil, True);
              disposeObject(lst);
              inc(Result, mergeTo_.Count);

              disposeObject(m64);
              dbEng.ItemClose(itmHnd)
            end;
      until not dbEng.RecursionSearchNext(rs);
    end;
end;

function LoadDBPath(const dbEng: TObjectDataManager;
  const Path_, fileFilter: TPascalString; const mergeTo_: THashTextEngine): NativeInt;
var
  rs: TItemRecursionSearch;
  itmHnd: TItemHandle;
  m64: TMS64;
  te: THashTextEngine;
begin
  Result := 0;
  if not dbEng.FieldExists(Path_) then
      exit;

  if dbEng.RecursionSearchFirst(Path_, '*', rs) then
    begin
      repeat
        if rs.ReturnHeader.ID = DB_Header_Item_ID then
          if umlMultipleMatch(fileFilter, rs.ReturnHeader.Name) then
            begin
              dbEng.ItemFastOpen(rs.ReturnHeader.CurrentHeader, itmHnd);
              m64 := TMS64.Create;
              dbEng.ItemReadToStream(itmHnd, m64);
              m64.Position := 0;

              // merge now
              te := THashTextEngine.Create;
              te.LoadFromStream(m64);
              mergeTo_.Merge(te);
              disposeObject(te);
              inc(Result, mergeTo_.TotalCount);

              disposeObject(m64);
              dbEng.ItemClose(itmHnd)
            end;
      until not dbEng.RecursionSearchNext(rs);
    end;
end;

function LoadPath(const Path_, fileFilter: TPascalString; const mergeTo_: THashStringList): NativeInt;
var
  fArry: U_StringArray;
  pArry: U_StringArray;
  i: Integer;
  ori: NativeInt;
begin
  Result := 0;
  if not umlDirectoryExists(Path_) then
      exit;

  fArry := umlGet_File_Full_Array(Path_);
  for i := low(fArry) to high(fArry) do
    if umlMultipleMatch(fileFilter, umlGetFileName(fArry[i])) then
      begin
        ori := mergeTo_.Count;
        mergeTo_.LoadFromFile(fArry[i]);
        inc(Result, mergeTo_.Count - ori);
      end;
  SetLength(fArry, 0);

  pArry := umlGet_Path_Full_Array(Path_);
  for i := low(pArry) to high(pArry) do
      inc(Result, LoadPath(pArry[i], fileFilter, mergeTo_));
  SetLength(pArry, 0);
end;

function LoadPath(const Path_, fileFilter: TPascalString; const mergeTo_: THashList): NativeInt;
var
  fArry: U_StringArray;
  pArry: U_StringArray;
  i, j: Integer;
  lst: TListPascalString;
  ori: NativeInt;
begin
  Result := 0;
  if not umlDirectoryExists(Path_) then
      exit;

  fArry := umlGet_File_Full_Array(Path_);
  for i := low(fArry) to high(fArry) do
    if umlMultipleMatch(fileFilter, umlGetFileName(fArry[i])) then
      begin
        ori := mergeTo_.Count;

        lst := TListPascalString.Create;
        lst.LoadFromFile(fArry[i]);
        for j := 0 to lst.Count - 1 do
            mergeTo_.Add(lst[j], nil, True);
        disposeObject(lst);

        inc(Result, mergeTo_.Count - ori);
      end;
  SetLength(fArry, 0);

  pArry := umlGet_Path_Full_Array(Path_);
  for i := low(pArry) to high(pArry) do
      inc(Result, LoadPath(pArry[i], fileFilter, mergeTo_));
  SetLength(pArry, 0);
end;

function LoadPath(const Path_, fileFilter: TPascalString; const mergeTo_: THashTextEngine): NativeInt;
var
  fArry: U_StringArray;
  pArry: U_StringArray;
  te: THashTextEngine;
  i: Integer;
  ori: NativeInt;
begin
  Result := 0;
  if not umlDirectoryExists(Path_) then
      exit;

  fArry := umlGet_File_Full_Array(Path_);
  for i := low(fArry) to high(fArry) do
    if umlMultipleMatch(fileFilter, umlGetFileName(fArry[i])) then
      begin
        ori := mergeTo_.TotalCount;

        te := THashTextEngine.Create;
        te.LoadFromFile(fArry[i]);
        mergeTo_.Merge(te);
        disposeObject(te);

        inc(Result, mergeTo_.TotalCount - ori);
      end;
  SetLength(fArry, 0);

  pArry := umlGet_Path_Full_Array(Path_);
  for i := low(pArry) to high(pArry) do
      inc(Result, LoadPath(pArry[i], fileFilter, mergeTo_));
  SetLength(pArry, 0);
end;

function LoadAndMergeDict(const ROOT_: TPascalString): NativeInt;
var
  dict_: TDictStyle;
  r: NativeInt;
  ph: TPascalString;
begin
  WaitGBKMediaInit;
  GBKMediaInited.V := False;

  Result := 0;
  try
    for dict_ in cAllDict do
      begin
        ph := GBKStorePath(ROOT_, dict_);
        if not umlDirectoryExists(ph) then
            umlCreateDirectory(ph);

        r := 0;

        case dict_ of
          dsChar: r := LoadPath(ph, '*.txt', CharDict);
          dsPY: r := LoadPath(ph, '*.txt', PYDict);
          dsS2T: r := LoadPath(ph, '*.txt', S2TDict);
          dsT2HK: r := LoadPath(ph, '*.txt', T2HKDict);
          dsT2S: r := LoadPath(ph, '*.txt', T2SDict);
          dsT2TW: r := LoadPath(ph, '*.txt', T2TWDict);
          dsWordPart: r := LoadPath(ph, '*.ini;*.txt', WordPartDict);
          dsWillVec: r := LoadPath(ph, '*.ini;*.txt', WillVecDict);
          dsWordVec: r := LoadPath(ph, '*.ini;*.txt', WordVecDict);
          dsBadEmotion: r := LoadPath(ph, '*.txt', BadEmotionDict);
          dsBadRep: r := LoadPath(ph, '*.txt', BadRepDict);
          dsGoodEmotion: r := LoadPath(ph, '*.txt', GoodEmotionDict);
          dsGoodRep: r := LoadPath(ph, '*.txt', GoodRepDict);
          dsBigKey: r := LoadPath(ph, '*.txt', bigKeyDict);
          dsBigWord: r := LoadPath(ph, '*.txt', bigWordDict);
        end;

        DoStatus('%s loaded %d ...', [cDictName[dict_], r]);
        inc(Result, r);
      end;
  finally
      GBKMediaInited.V := True;
  end;
end;

function LoadAndMergeDict(const DBEng_: TObjectDataManager): NativeInt;
var
  dict_: TDictStyle;
  r: NativeInt;
  ph: TPascalString;
begin
  WaitGBKMediaInit;
  GBKMediaInited.V := False;

  Result := 0;
  try
    for dict_ in cAllDict do
      begin
        ph := GBKDBStorePath('/', dict_);
        if not DBEng_.FieldExists(ph) then
            DBEng_.CreateField(ph, '');

        r := 0;

        case dict_ of
          dsChar: r := LoadDBPath(DBEng_, ph, '*.txt', CharDict);
          dsPY: r := LoadDBPath(DBEng_, ph, '*.txt', PYDict);
          dsS2T: r := LoadDBPath(DBEng_, ph, '*.txt', S2TDict);
          dsT2HK: r := LoadDBPath(DBEng_, ph, '*.txt', T2HKDict);
          dsT2S: r := LoadDBPath(DBEng_, ph, '*.txt', T2SDict);
          dsT2TW: r := LoadDBPath(DBEng_, ph, '*.txt', T2TWDict);
          dsWordPart: r := LoadDBPath(DBEng_, ph, '*.ini;*.txt', WordPartDict);
          dsWillVec: r := LoadDBPath(DBEng_, ph, '*.ini;*.txt', WillVecDict);
          dsWordVec: r := LoadDBPath(DBEng_, ph, '*.ini;*.txt', WordVecDict);
          dsBadEmotion: r := LoadDBPath(DBEng_, ph, '*.txt', BadEmotionDict);
          dsBadRep: r := LoadDBPath(DBEng_, ph, '*.txt', BadRepDict);
          dsGoodEmotion: r := LoadDBPath(DBEng_, ph, '*.txt', GoodEmotionDict);
          dsGoodRep: r := LoadDBPath(DBEng_, ph, '*.txt', GoodRepDict);
          dsBigKey: r := LoadDBPath(DBEng_, ph, '*.txt', bigKeyDict);
          dsBigWord: r := LoadDBPath(DBEng_, ph, '*.txt', bigWordDict);
        end;

        DoStatus('%s loaded %d ...', [cDictName[dict_], r]);
        inc(Result, r);
      end;
  finally
      GBKMediaInited.V := True;
  end;
end;

procedure InitEmptyDBFile(const dbFile: TPascalString);
var
  m64: TMS64;
begin
  with InitEmptyDBStream() do
    begin
      SaveToFile(dbFile);
      Free;
    end;
end;

function InitEmptyDBStream: TMS64;
var
  dbEng: TObjectDataManager;
  dict_: TDictStyle;
begin
  Result := TMS64.CustomCreate($FFFF);
  dbEng := TObjectDataManagerOfCache.CreateAsStream($FF, Result, '', DBmarshal.ID, False, True, False);
  for dict_ in cAllDict do
      dbEng.CreateField(GBKDBStorePath('/', dict_), '');
  disposeObject(dbEng);
end;

function GetGBKTextEngineDict(dbEng: TObjectDataManagerOfCache; fn: U_String; hashSiz: NativeInt): THashTextEngine;
var
  stream: TMS64;
begin
  stream := TMS64.Create;
  dbEng.ItemReadToStream('/', fn, stream);
  stream.Position := 0;

  Result := THashTextEngine.Create(hashSiz);
  Result.LoadFromStream(stream);
  disposeObject(stream);
end;

function GetGBKHashStringDict(dbEng: TObjectDataManagerOfCache; fn: U_String; hashSiz: NativeInt): THashStringList;
var
  stream: TMS64;
begin
  stream := TMS64.Create;
  dbEng.ItemReadToStream('/', fn, stream);
  stream.Position := 0;
  Result := THashStringList.CustomCreate(hashSiz);
  Result.LoadFromStream(stream);
  disposeObject(stream);
end;

function GetGBKHashDict(dbEng: TObjectDataManagerOfCache; fn: U_String; hashSiz: NativeInt): THashList;
var
  stream: TMS64;
  lst: TListPascalString;
  i: Integer;
begin
  stream := TMS64.Create;
  dbEng.ItemReadToStream('/', fn, stream);
  stream.Position := 0;

  Result := THashList.CustomCreate(hashSiz);

  lst := TListPascalString.Create;
  lst.LoadFromStream(stream);
  disposeObject(stream);
  for i := 0 to lst.Count - 1 do
      Result.Add(lst[i], nil, True);
  disposeObject(lst);
end;

// Where the flat *.BuildIn files live when the exe carries no PE resource.
// Windows reads the RCDATA payload built by build_res.ps1; every other target
// has no PE resource at all, so TCore_ResourceStream hands back nothing and the
// init thread used to die silently -- leaving WaitGBKMediaInit spinning forever.
// A directory of flat BuildIn files (the same payloads that went into GBK.RES)
// is the portable substitute.  Candidates are tried in order: $Z_GBK_DIR, then
// GBK\ beside the exe, then GBK\ under the current directory.
function GBK_Dict_Dir_(const Root_: SystemString): SystemString;
var
  cand, exeDir, cwd: SystemString;
begin
  Result := '';
  cand := GetEnvironmentVariable('Z_GBK_DIR');
  if (cand <> '') and DirectoryExists(cand) then
    begin
      Result := cand;
      exit;
    end;

  exeDir := ExtractFileDir(ParamStr(0));
  cwd := GetCurrentDir;
  if DirectoryExists(exeDir + PathDelim + 'GBK') then
      Result := exeDir + PathDelim + 'GBK'
  else if DirectoryExists(exeDir + PathDelim + 'gbk') then
      Result := exeDir + PathDelim + 'gbk'
  else if DirectoryExists(cwd + PathDelim + 'GBK') then
      Result := cwd + PathDelim + 'GBK'
  else if DirectoryExists(cwd + PathDelim + 'gbk') then
      Result := cwd + PathDelim + 'gbk';
end;

function DictFile_Stream_(const Dir_, fName_: SystemString): TMS64;
var
  fn: SystemString;
begin
  Result := TMS64.Create;
  if Dir_ <> '' then
    begin
      fn := Dir_ + PathDelim + fName_;
      if FileExists(fn) then
          Result.LoadFromFile(fn);
    end;
end;

// Rebuild every dictionary from flat BuildIn files.  Returns the number of
// dictionaries that actually loaded, so a caller can tell "no directory" from
// "directory present but only some files".
function LoadGBKDicts_From_Dir_(const Dir_: SystemString): Integer;
var
  s: TMS64;
  lst: TListPascalString;
  i: Integer;
begin
  Result := 0;
  if Dir_ = '' then
      exit;
  if not FileExists(Dir_ + PathDelim + 'CharDict.BuildIn') then
      exit;

  s := DictFile_Stream_(Dir_, 'CharDict.BuildIn');
  CharDict := THashStringList.CustomCreate(20000);
  CharDict.LoadFromStream(s);
  disposeObject(s);
  inc(Result);

  s := DictFile_Stream_(Dir_, 'PYDict.BuildIn');
  PYDict := THashStringList.CustomCreate(20000);
  PYDict.LoadFromStream(s);
  disposeObject(s);
  inc(Result);

  s := DictFile_Stream_(Dir_, 'S2T.BuildIn');
  S2TDict := THashStringList.CustomCreate(20000);
  S2TDict.LoadFromStream(s);
  disposeObject(s);
  inc(Result);

  s := DictFile_Stream_(Dir_, 'T2HK.BuildIn');
  T2HKDict := THashStringList.CustomCreate(20000);
  T2HKDict.LoadFromStream(s);
  disposeObject(s);
  inc(Result);

  s := DictFile_Stream_(Dir_, 'T2S.BuildIn');
  T2SDict := THashStringList.CustomCreate(20000);
  T2SDict.LoadFromStream(s);
  disposeObject(s);
  inc(Result);

  s := DictFile_Stream_(Dir_, 'T2TW.BuildIn');
  T2TWDict := THashStringList.CustomCreate(20000);
  T2TWDict.LoadFromStream(s);
  disposeObject(s);
  inc(Result);

  s := DictFile_Stream_(Dir_, 'WordPart.BuildIn');
  WordPartDict := THashTextEngine.Create(50000);
  WordPartDict.LoadFromStream(s);
  disposeObject(s);
  inc(Result);

  s := DictFile_Stream_(Dir_, 'WillVec.BuildIn');
  WillVecDict := THashTextEngine.Create(5000);
  WillVecDict.LoadFromStream(s);
  disposeObject(s);
  inc(Result);

  s := DictFile_Stream_(Dir_, 'WordVec.BuildIn');
  WordVecDict := THashTextEngine.Create(5000);
  WordVecDict.LoadFromStream(s);
  disposeObject(s);
  inc(Result);

  s := DictFile_Stream_(Dir_, 'BadEmotion.BuildIn');
  BadEmotionDict := THashList.CustomCreate(20000);
  lst := TListPascalString.Create;
  lst.LoadFromStream(s);
  for i := 0 to lst.Count - 1 do
      BadEmotionDict.Add(lst[i], nil, True);
  disposeObject(lst);
  disposeObject(s);
  inc(Result);

  s := DictFile_Stream_(Dir_, 'BadRep.BuildIn');
  BadRepDict := THashList.CustomCreate(20000);
  lst := TListPascalString.Create;
  lst.LoadFromStream(s);
  for i := 0 to lst.Count - 1 do
      BadRepDict.Add(lst[i], nil, True);
  disposeObject(lst);
  disposeObject(s);
  inc(Result);

  s := DictFile_Stream_(Dir_, 'GoodEmotion.BuildIn');
  GoodEmotionDict := THashList.CustomCreate(20000);
  lst := TListPascalString.Create;
  lst.LoadFromStream(s);
  for i := 0 to lst.Count - 1 do
      GoodEmotionDict.Add(lst[i], nil, True);
  disposeObject(lst);
  disposeObject(s);
  inc(Result);

  s := DictFile_Stream_(Dir_, 'GoodRep.BuildIn');
  GoodRepDict := THashList.CustomCreate(20000);
  lst := TListPascalString.Create;
  lst.LoadFromStream(s);
  for i := 0 to lst.Count - 1 do
      GoodRepDict.Add(lst[i], nil, True);
  disposeObject(lst);
  disposeObject(s);
  inc(Result);

  s := DictFile_Stream_(Dir_, 'MiniKey.BuildIn');
  bigKeyDict := THashStringList.CustomCreate(200 * 10000);
  bigKeyDict.LoadFromStream(s);
  disposeObject(s);
  inc(Result);

  s := DictFile_Stream_(Dir_, 'MiniDict.BuildIn');
  bigWordDict := THashList.CustomCreate(200 * 10000);
  lst := TListPascalString.Create;
  lst.LoadFromStream(s);
  for i := 0 to lst.Count - 1 do
      bigWordDict.Add(lst[i], nil, True);
  disposeObject(lst);
  disposeObject(s);
  inc(Result);
end;

procedure InitGBKMediaThread();
var
  dbEng: TObjectDataManagerOfCache;
  rs: TCore_ResourceStream;
  tmpStream_: TMS64;
  dir_: SystemString;
  loaded: Integer;
begin
  try
    dir_ := GBK_Dict_Dir_('');
    rs := nil;
    tmpStream_ := nil;
    try
        rs := TCore_ResourceStream.Create(HInstance, 'GBK', RT_RCDATA);
        tmpStream_ := TMS64.Create;
        DecompressStream(rs, tmpStream_);
    except
      // No PE resource on this target (linux / freebsd / arm64): fall through
      // to the flat file directory instead of leaving the waiters hanging.
      if rs <> nil then
          disposeObject(rs);
      if tmpStream_ <> nil then
          disposeObject(tmpStream_);
      tmpStream_ := nil;
    end;

    if tmpStream_ <> nil then
      begin
        disposeObject(rs);
        dbEng := TObjectDataManagerOfCache.CreateAsStream(tmpStream_, '', DBmarshal.ID, True, False, True);

        // base gbk dict
        CharDict := GetGBKHashStringDict(dbEng, 'CharDict.BuildIn', 20000);
        PYDict := GetGBKHashStringDict(dbEng, 'PYDict.BuildIn', 20000);
        S2TDict := GetGBKHashStringDict(dbEng, 'S2T.BuildIn', 20000);
        T2HKDict := GetGBKHashStringDict(dbEng, 'T2HK.BuildIn', 20000);
        T2SDict := GetGBKHashStringDict(dbEng, 'T2S.BuildIn', 20000);
        T2TWDict := GetGBKHashStringDict(dbEng, 'T2TW.BuildIn', 20000);

        // word part dict
        WordPartDict := GetGBKTextEngineDict(dbEng, 'WordPart.BuildIn', 50000);

        // will vec dict
        WillVecDict := GetGBKTextEngineDict(dbEng, 'WillVec.BuildIn', 5000);
        WordVecDict := GetGBKTextEngineDict(dbEng, 'WordVec.BuildIn', 5000);

        // emotion and rep dict
        BadEmotionDict := GetGBKHashDict(dbEng, 'BadEmotion.BuildIn', 20000);
        BadRepDict := GetGBKHashDict(dbEng, 'BadRep.BuildIn', 20000);
        GoodEmotionDict := GetGBKHashDict(dbEng, 'GoodEmotion.BuildIn', 20000);
        GoodRepDict := GetGBKHashDict(dbEng, 'GoodRep.BuildIn', 20000);

        // big key
        bigKeyDict := GetGBKHashStringDict(dbEng, 'MiniKey.BuildIn', 200 * 10000);
        // big word
        bigWordDict := GetGBKHashDict(dbEng, 'MiniDict.BuildIn', 200 * 10000);

        disposeObject(dbEng);
      end
    else
      begin
        // portable path: flat BuildIn files, no PE resource involved
        loaded := 0;
        if dir_ <> '' then
          try
              loaded := LoadGBKDicts_From_Dir_(dir_);
          except
              loaded := 0;
          end;
        if loaded = 0 then
            DoStatus('GBK dictionaries unavailable (no resource, no %s)', [dir_]);
      end;
  finally
      // Always release the waiters: a dead init thread must never deadlock
      // WaitGBKMediaInit / GBKIsBusy on any platform.
      GBKMediaInited.V := True;
  end;
end;

procedure FreeGBKMedia;
begin
  WaitGBKMediaInit;
  disposeObject([WordPartDict]);
  disposeObject([WillVecDict, WordVecDict]);
  disposeObject([BadEmotionDict, BadRepDict, GoodEmotionDict, GoodRepDict]);
  disposeObject([CharDict, PYDict, S2TDict, T2HKDict, T2SDict, T2TWDict]);
  disposeObject(bigKeyDict);
  disposeObject(bigWordDict);
end;

procedure WaitGBKMediaInit;
begin
  while not GBKMediaInited.V do
      TCompute.Sleep(10);
end;

function GBKIsBusy: Boolean;
begin
  Result := not GBKMediaInited.V;
end;

initialization

GBKMediaInited := TAtomBool.Create(False);
GBKProgressInfo := TAtomString.Create('');
TCompute.RunC_NP(InitGBKMediaThread);

finalization

FreeGBKMedia;
DisposeObjectAndNil(GBKMediaInited);
DisposeObjectAndNil(GBKProgressInfo);

end.
