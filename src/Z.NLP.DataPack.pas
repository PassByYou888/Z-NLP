{
  Z.NLP.DataPack - ship the NLP data set inside the executable.

  Why this unit exists
  --------------------
  Every Z.NLP consumer starts by asking Z.NLP.Env for the data root, and the
  answer has always been a directory on disk (nlp_data\lexicon, nlp_data\corpus).
  That is fine on a developer machine and wrong for anything shipped: the user
  copies one .exe, double-clicks it, and gets "0 words loaded" because the data
  never travelled with the binary.

  So the data set is packed, once, into a Z object-store container (the same
  single-file package Z.ZDB.FilePackage_LIB builds for every other Z program),
  that container is linked into the executable as an RCDATA resource, and this
  unit unpacks it back into a cache directory on first start.  After that,
  Z.NLP.Env points at the cache and every existing loader - including the ones
  that read files through Z.Core TCore_FileStream and Z list helpers - works
  untouched.

  Why unpack instead of reading from memory
  -----------------------------------------
  Z.NLP.Bayes, Z.NLP.Corpus, Z.NLP.Correct, Z.NLP.NewWord and Z.NLP.Keyword open
  files by path; they do not go through a stream facade.  Teaching all of them a
  virtual file system would be a rewrite with a new failure mode on every table.
  Unpacking one 33 MB package takes about a second, happens once per payload,
  and leaves the rest of the library exactly as it was.  The package identity is
  size plus an FNV-1a hash of its bytes, so a new build with different data
  lands in a fresh directory and an old cache is never mistaken for it.

  Pack layout
  -----------
  The container keeps the directory tree: packing nlp_data\ with a filter of
  *.txt produces fields lexicon and corpus, each holding its files by name, and
  extraction gives the tree back byte for byte.  Item names inside a field are
  file names, so two files with the same name in different directories are not
  supported by the container - the data set has no such pair, and
  NLP_Pack_Build_ reports the collision instead of silently dropping one.

  What the caller does
  --------------------
    // in the .dpr, right after Application.Initialize:
    if not NLP_Boot_( '') then
        ; // no embedded pack: the normal on-disk search still applies

  That is the whole integration.  NLP_DataRoot_ then answers with the cache
  directory, NLP_DataRootSource_ says 'pack:...', and every table loads as
  usual.  NLP_Boot_Banner_ gives one line for the start-up log.
}

unit Z.NLP.DataPack;



{ Platform scope
  -------------
  Delphi on every target: the container is an RCDATA resource read through
  Z.Core's TCore_ResourceStream, which is platform-neutral, so Win32, Win64,
  Android, iOS, Linux64 and macOS all build this file.  The Windows-only calls that used to
  block that (FindResource, GetCommandLineW, GetCurrentProcessId, GetTickCount)
  are replaced by portable equivalents above the implementation: a
  resource-stream probe, ParamStr, a tick tag, and Z.Core's GetTimeTick.

  Free Pascal: the same implementation.  System.IOUtils and System.Types are
  gone: the directory walk, the recursive delete and the file size are local
  helpers over FindFirst/SearchRec, so pack, unpack, cache boot and verification
  work on FPC too.  The one remaining platform split is the embedded resource,
  which only an executable on Windows can carry: on unix NLP_Pack_Embedded_*_
  answers "absent" and the data root comes from a directory or a pack file.
}



{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}

interface

uses SysUtils, Z.PascalStrings, Z.UPascalStrings, Z.Core, Z.UnicodeMixedLib, Z.ListEngine, Z.NLP.Corpus,
  Z.MemoryStream, Z.ZDB, Z.ZDB.ObjectData_LIB, Z.ZDB.FilePackage_LIB, Z.NLP.Env;

const
  // Resource name the packer links the container under.  It must match the
  // first field of the .rc file the build script generates.
  NLP_Pack_Resource_Name = 'NLP_DATA_PACK';

  // First bytes of a compressed container.  A bare container starts with the Z
  // object-store header, so the two can never be confused, and a pack written by
  // an older tool still opens: no magic means "not compressed".
  NLP_Pack_Magic: array [0 .. 7] of AnsiChar = ('N', 'L', 'P', 'Z', 'D', 'B', '0', '1');

  // Written into a cache directory once extraction has finished.  A directory
  // without it is treated as half-extracted and rebuilt: a killed process must
  // not leave behind a data root that is missing the last few tables.
  NLP_Pack_Marker_Name = '.nlp_pack';

type
  // Where the tables should come from.  The caller picks one; the library never
  // silently switches to another, except for dsAuto, which is documented below.
  TNLP_Data_Source = (dsAuto,        // embedded pack when the exe carries one, else the on-disk search
    dsEmbedded,                      // the pack linked into this exe (RCDATA)
    dsPackFile,                      // a container file handed over by path
    dsDirectory);                    // a ready-made data directory, used where it is

  // Where NLP_Boot_ got the data from, for banners and for the demo's report.
  TNLP_Boot_Kind = (bkNone,          // nothing usable: no pack, no data
    bkEmbedded_Extract,              // resource present, unpacked now
    bkEmbedded_Cache,                // resource present, cache already valid
    bkEmbedded_Missing,              // resource present but unpacking failed
    bkExternal,                      // no resource, on-disk data found by Z.NLP.Env
    bkPackFile_Extract,              // container file given by path, unpacked now
    bkPackFile_Cache,                // container file given by path, cache already valid
    bkPackFile_Missing,              // the file is missing or cannot be unpacked
    bkDirectory);                    // a directory was handed over and used in place

  TNLP_Boot_Stat = record
    Kind: TNLP_Boot_Kind;
    Source: TNLP_Data_Source; // what was asked for
    Arg: SystemString;        // the path asked for, '' for the embedded pack
    Pack_Bytes: Int64;      // size of the container used, 0 for a plain directory
    Pack_Key: SystemString; // '<size>-<fnv32 hex>', also the cache folder name
    Codec: SystemString;    // 'zlib', 'lz4', … for a container; 'none' when bare
    Extract_MS: Cardinal;   // wall time of this boot's unpack, 0 on cache hit
    Files: Integer;         // files in the data root afterwards
    Bytes: Int64;          // bytes in the data root afterwards
    Data_Root: SystemString;
    Cache_Dir: SystemString;
    Error: SystemString;   // non-empty only for the _Missing kinds
  end;

// Pack every file below SrcDir_ (recursively, matched by Filter_) into one
// container file.  Returns the number of files stored, or -1 when the source
// directory is missing or the container could not be written.  A name collision
// between two sub directories is reported through Status_ and yields -1: the
// container cannot hold both and losing one silently is worse than failing.
//
// Codec_ is how hard the finished container gets squeezed:
//   scmZLIB      native zlib, ~2.96x on this data set, 3.5 s per 33 MB (default)
//   scmZLIB_Max  ~2.99x but 16 s - the extra 0.2 MB is not worth it
//   scmLZ4       1.94x in 0.6 s, for pack-and-go builds
//   scmNone      bare container, exactly what earlier tools produced
// Compression wraps the whole container in one stream instead of squeezing item
// by item: the dictionary files share vocabulary, so one stream finds matches
// across file boundaries.  Anything written by an older tool still unpacks.
function NLP_Pack_Build_(const SrcDir_, OutFile_: SystemString; const Filter_: SystemString = '*.*';
  Codec_: TSelectCompressionMethod = scmZLIB): Integer;

// True when FileName_ starts with our container magic, i.e. gets decompressed on
// the way back out.
function NLP_Pack_Is_Compressed_(const FileName_: SystemString): Boolean;

// 'zlib' / 'lz4' / 'snappy' / 'deflate' / 'brrc' / 'none', for logs and reports.
function NLP_Pack_Codec_Text_(const FileName_: SystemString): SystemString;

// Codec of the pack compiled into this exe ('none' when the resource is a bare
// container, '' when there is no resource at all).
function NLP_Pack_Embedded_Codec_Text_: SystemString;

// Unpack a container file into DestDir_ (created on demand).  Files_ and Bytes_
// describe the result, counted by walking the extracted tree rather than by
// trusting the container's own bookkeeping.
function NLP_Pack_Extract_(const PackFile_, DestDir_: SystemString;
  var Files_: Integer; var Bytes_: Int64): Boolean;

// Same, from a stream that already holds the container - this is the path the
// embedded resource takes, so the package never has to touch the disk to be
// opened.
function NLP_Pack_Extract_Stream_(S: TCore_Stream; const DestDir_: SystemString;
  var Files_: Integer; var Bytes_: Int64): Boolean;

// An entry name inside a container is data, not a path we trust.  A hostile or
// broken pack can carry '..' segments, a leading '/' or a drive letter, and
// joining that onto the destination would write outside the cache directory -
// with a pack handed over by somebody else that is an arbitrary file write.
// This folds both separators to the platform one, removes a drive/root prefix
// and drops every empty, '.' and '..' segment, keeping only the relative layout
// the format actually uses.  '' means the entry has no usable name and must be
// skipped.  Callers join the result under a directory with umlCombineFileName.
function NLP_Pack_Safe_Name_(const Name_: SystemString): SystemString;

// Round-trip check: extract PackFile_ to a scratch directory and compare every
// file below SrcDir_ by size and MD5.  Returns the number of files verified, or
// -1 at the first mismatch.  Z.ZDB's own TestFileInDB is not used: it builds its
// hash table name->md5 and then looks up md5, so it reports every file as
// unverified even for a perfect package.
function NLP_Pack_Self_Test_(const SrcDir_, PackFile_: SystemString;
  const Filter_: SystemString = '*.*'): Integer;

// True when this executable carries the pack resource.
function NLP_Pack_Embedded_Exists_: Boolean;

// '<size>-<fnv32 hex>' of the embedded pack, or '' when there is none.
function NLP_Pack_Embedded_Key_: SystemString;

// Point Z.NLP.Env at the unpacked data, unpacking first when the cache is cold.
// Cache_Dir_ empty means %LOCALAPPDATA%\Z.NLP.DataPack, falling back to the
// temp directory when the profile is not available.  Returns True when the data
// root is usable afterwards, whether it came from the pack or from disk.
//
// Call it once, before the first NLP_DataRoot_ use.  Calling it twice is
// harmless: the second call sees a valid cache and does nothing.
function NLP_Boot_(const Cache_Dir_: SystemString = ''): Boolean;

// Same as NLP_Boot_, but the source is decided here instead of guessed: a
// directory used in place, a container file unpacked into the cache, or the
// pack this exe carries.  Call it once, before the first NLP_DataRoot_ use;
// call NLP_Boot_Forget_ before a second call when switching sources at run time.
function NLP_Boot_Ex_(Source_: TNLP_Data_Source; const Arg_: SystemString;
  const Cache_Dir_: SystemString = ''): Boolean;

// Read '--nlp-data=DIR', '--nlp-pack=FILE', '--nlp-embed' and '--nlp-cache=DIR'
// out of a command line; '=' may be replaced by a space.  Returns True when a
// source directive was found, and fills Cache_Dir_ either way.  NLP_Boot_ calls
// this itself, so a program that only calls NLP_Boot_ gets the switches for free.
function NLP_Switch_Parse_(const Cmd_: SystemString; var Source_: TNLP_Data_Source;
  var Arg_, Cache_Dir_: SystemString): Boolean;

// '<size>-<fnv32 hex>' of a container file, the same shape as the embedded key,
// so identical content shares one cache directory however it arrives.  '' when
// the file cannot be read.
function NLP_Pack_File_Key_(const FileName_: SystemString): SystemString;

// 'auto' / 'embedded' / 'pack-file' / 'directory', for logs and status bars.
function NLP_Data_Source_Text_(S: TNLP_Data_Source): SystemString;

// Result of the last NLP_Boot_.
function NLP_Boot_Stat_: TNLP_Boot_Stat;

// Forget the last boot so the next NLP_Boot_ runs again.  Only a demo or a test
// that wants to show "first start unpacks, later starts hit the cache" needs
// this; a normal program boots once and never calls it.  The data root itself is
// left alone until the next boot sets it again.
procedure NLP_Boot_Forget_;

// One line for the start-up banner, e.g.
//   'data: embedded pack 11.3 MB (zlib, 2.95x) -> cache hit 25 files ...'
function NLP_Boot_Banner_: SystemString;

// ---------------------------------------------------------------------------
// progress and background unpack
// ---------------------------------------------------------------------------

// 0..100 and a short line ('解压数据包…', '解包 7/25：freq_all.txt') for a status
// bar.  Valid during both boot paths; the synchronous one simply ends at 100.
function NLP_Boot_Progress_: Integer;
function NLP_Boot_Progress_Text_: SystemString;

// True while a background boot started by NLP_Boot_Begin_ is still running.
function NLP_Boot_Busy_: Boolean;

// Unpack on a worker thread, so a window can be painted and a progress bar can
// move while the cache is being filled.  Call NLP_Boot_Wait_ before the first
// use of anything that reads data (a pipeline, a table loader); it blocks and
// returns what NLP_Boot_ would have returned.  The synchronous NLP_Boot_ stays
// the right call for console tools.
procedure NLP_Boot_Begin_(Source_: TNLP_Data_Source; const Arg_: SystemString;
  const Cache_Dir_: SystemString = '');
procedure NLP_Boot_Begin_Auto_(const Cache_Dir_: SystemString = '');
function NLP_Boot_Wait_: Boolean;

// Directory of the exe-relative pack resource, exposed for tooling that wants
// to write the unpacked tree somewhere else next time.
function NLP_Pack_Default_Cache_Dir_: SystemString;

// Count files and bytes below a directory, for reports.  Our marker file is not
// counted, so the number matches the payload of a pack.
procedure NLP_Pack_Measure_(const Dir_: SystemString; var Files_: Integer; var Bytes_: Int64);

implementation

{
  The Windows unit is imported only on Windows: the POSIX and mobile Delphi
  RTLs do not ship it, and the single API used from it (FindResource) is
  replaced below by a resource-stream probe.
}
uses
  {$IFDEF MSWINDOWS}Windows, {$ENDIF}Z.ZDB.ItemStream_LIB;

const
  // RCDATA resource type id, in the PChar form TResourceStream.Create wants.
  // Winapi.Windows exports it as RT_RCDATA; the non-Windows RTLs do not.
  NLP_RT_RCDATA: PChar = PChar(10);

var
  G_Stat: TNLP_Boot_Stat;
  G_Booted: Boolean = False;
  G_Key_Cached: Boolean = False;
  G_Key: SystemString;
  // 0..100 plus a line of text, written by whichever boot path is running (the
  // synchronous one or the worker task) and read by a UI timer.
  G_Prog: Integer = 0;
  G_Prog_Text: SystemString = '';
  G_Last_Item_Error: SystemString = '';
  G_Async: TCore_Object;

function Status_: SystemString; forward;

// Windows-only RCDATA access, re-exported as a stream so the boot paths do not
// care which platform they run on.  Forward because the codec probe uses it.
function Open_Embedded_Stream_: TCore_Stream; forward;

// Millisecond tick with the Cardinal shape GetTickCount used to give.  Z.Core's
// GetTimeTick is the portable source; only the low 32 bits matter to the
// elapsed-time arithmetic below, which subtracts as before.
function NLP_Tick_: Cardinal;
begin
  Result := Cardinal(GetTimeTick());
end;

// Scratch-name tag, replacing GetCurrentProcessId, which the POSIX and mobile
// RTLs do not export.  The tick separates two runs, the caller adds randomness.
function NLP_Tick_Tag_: SystemString;
begin
  Result := IntToStr(NLP_Tick_);
end;


// ---------------------------------------------------------------------------
// small helpers
// ---------------------------------------------------------------------------

// Environment variable, without System.IOUtils.  FPC's SysUtils has no
// one-argument accessor and the Windows unit's three-argument one is the only
// overload in scope, so it is called directly there; a POSIX build has no such
// API at all, and the only name the callers need is TEMP, which defaults to
// /tmp anyway.
function Env_Of_(const Name_: SystemString): SystemString;
begin
  Result := '';
  {$IFDEF MSWINDOWS}
  SetLength(Result, 4096);
  if GetEnvironmentVariableW(PWideChar(Name_), PWideChar(Result), 4096) = 0 then
      Result := ''
  else
      SetLength(Result, GetEnvironmentVariableW(PWideChar(Name_), PWideChar(Result), 4096));
  {$ENDIF}
end;

// Temp directory: TEMP on Windows, /tmp on unix (the POSIX default, and what
// TMPDIR is set to in practice).
function Temp_Dir_( ): SystemString;
begin
  Result := '';
  {$IFDEF MSWINDOWS}
  Result := Env_Of_('TEMP');
  if Result = '' then
      Result := Env_Of_('TMP');
  {$ELSE}
  Result := '/tmp';
  {$ENDIF}
  if Result = '' then
      Result := '.';
end;

// Size by opening the file, not by asking the RTL for a platform helper.
function File_Size_(const FileName_: SystemString): Int64;
var
  st: TCore_FileStream;
begin
  Result := 0;
  if not FileExists(FileName_) then
      Exit;
  try
      st := TCore_FileStream.Create(FileName_, fmOpenRead or fmShareDenyNone);
  try
      Result := st.Size;
  finally
      DisposeObject(st);
  end;
  except
      Result := 0;
  end;
end;

// Recursive delete that tolerates a missing directory: every caller here is
// cleaning up after a failed attempt and must not raise from the cleanup path.
procedure Delete_Tree_(const Dir_: SystemString);
var
  sr: TSearchRec;
  rc: Integer;
  p: SystemString;
begin
  if not DirectoryExists(Dir_) then
      Exit;
  rc := FindFirst(IncludeTrailingPathDelimiter(Dir_) + '*', faAnyFile, sr);
  if rc = 0 then
    try
      repeat
        if (sr.Name = '') or (sr.Name = '.') or (sr.Name = '..') then
            Continue;
        p := IncludeTrailingPathDelimiter(Dir_) + sr.Name;
        if (sr.Attr and faDirectory) <> 0 then
            Delete_Tree_(p)
        else
          try
              SysUtils.DeleteFile(p);
          except
          end;
      until FindNext(sr) <> 0;
    finally
      SysUtils.FindClose(sr);
    end;
  try
      SysUtils.RemoveDir(Dir_);
  except
  end;
end;

// Sorted list for path batches: the walker must hand the same order to the
// manifest on every host, so the order comes from the list, not the file system.
// TListPascalString.Sort orders by CompareText, matching the old case-insensitive
// sorted TStringList; callers call Sort once after filling the list.
function Sorted_List_: TListPascalString;
begin
  Result := TListPascalString.Create;
end;

// Recursive, depth-limited file walk.  Ordering matters to the pack manifest:
// the same tree has to hash the same everywhere.
procedure Walk_Files_(const Dir_, Mask_: SystemString; Depth_: Integer;
  const List_: TListPascalString);
var
  names, dirs: TListPascalString;
  sr: TSearchRec;
  rc, i: Integer;
  p: SystemString;
begin
  if Depth_ > 16 then
      Exit;
  names := Sorted_List_;
  dirs := Sorted_List_;
  try
      rc := FindFirst(IncludeTrailingPathDelimiter(Dir_) + '*', faAnyFile, sr);
      if rc = 0 then
        try
          repeat
            if (sr.Name = '') or (sr.Name = '.') or (sr.Name = '..') then
                Continue;
            if sr.Name[1] = '.' then
                Continue;
            p := IncludeTrailingPathDelimiter(Dir_) + sr.Name;
            if (sr.Attr and faDirectory) <> 0 then
                dirs.Add(p)
            else if NLP_Mask_Match_(sr.Name, Mask_) then
                names.Add(p);
          until FindNext(sr) <> 0;
        finally
          SysUtils.FindClose(sr);
        end;
      names.Sort;
      dirs.Sort;
      for i := 0 to names.Count - 1 do
          List_.Add(names[i]);
      for i := 0 to dirs.Count - 1 do
        begin
          p := dirs[i];
          Walk_Files_(p, Mask_, Depth_ + 1, List_);
        end;
  finally
      DisposeObject(names);
      DisposeObject(dirs);
  end;
end;

function FNV1a_(const Buf; Len: NativeInt): Cardinal;
var
  p: PByte;
  i: NativeInt;
begin
  Result := 2166136261;
  p := @Buf;
  for i := 0 to Len - 1 do
    begin
      Result := Result xor p^;
      Result := Result * 16777619;
      Inc(p);
    end;
end;

function Cache_Dir_Of_(const Override: SystemString): SystemString;
begin
  if Override <> '' then
      Exit(ExtractFileDir(IncludeTrailingPathDelimiter(Override) + 'x'));
  Result := Env_Of_('LOCALAPPDATA');
  if Result = '' then
      Result := Temp_Dir_;
  Result := IncludeTrailingPathDelimiter(Result) + 'Z.NLP.DataPack';
end;

// Count files and bytes below Dir_ (recursive), ignoring the marker file so the
// reported size is the payload, not our bookkeeping.
procedure Measure_Dir_(const Dir_: SystemString; var Files_: Integer; var Bytes_: Int64);
var
  list: TListPascalString;
  i: Integer;
  fn: SystemString;
  sz: Int64;
begin
  if not DirectoryExists(Dir_) then
      Exit;
  list := Sorted_List_;
  try
      Walk_Files_(Dir_, '*', 0, list);
      list.Sort;
      for i := 0 to list.Count - 1 do
          begin
            fn := list[i];
            if SameText(ExtractFileName(fn), NLP_Pack_Marker_Name) then
                Continue;
            sz := File_Size_(fn);
            Inc(Files_);
            Inc(Bytes_, sz);
          end;
  finally
      DisposeObject(list);
  end;
end;

// Walk SrcDir_ and store 'relative\path|size|md5' lines, used by the verify
// pass.  Relative paths are lower-cased so the comparison does not depend on
// the case the container happened to store.
procedure Collect_Manifest_(const SrcDir_, Rel_, Filter_: SystemString; List_: TListPascalString);
var
  files: TListPascalString;
  i: Integer;
  root, fn, rel, md5: SystemString;
  st: TCore_FileStream;
  sz: Int64;
begin
  root := IncludeTrailingPathDelimiter(SrcDir_);
  if Rel_ <> '' then
      root := IncludeTrailingPathDelimiter(root + Rel_);
  files := Sorted_List_;
  try
      Walk_Files_(root, Filter_, 0, files);
      files.Sort;
      for i := 0 to files.Count - 1 do
          begin
            fn := files[i];
            if Pos(LowerCase(IncludeTrailingPathDelimiter(SrcDir_)), LowerCase(fn)) = 1 then
                rel := Copy(fn, Length(IncludeTrailingPathDelimiter(SrcDir_)) + 1, MaxInt)
            else
                rel := ExtractFileName(fn);
            sz := File_Size_(fn);
        md5 := '';
        try
          st := TCore_FileStream.Create(fn, fmOpenRead or fmShareDenyNone);
          try
            md5 := umlStreamMD5String(st).Text;
          finally
              DisposeObject(st);
          end;
        except
        end;
        List_.Add(LowerCase(rel) + '|' + IntToStr(sz) + '|' + md5);
      end;
  finally
      DisposeObject(files);
  end;
end;

// File-name collisions inside the container are fatal for a data set: the
// container keys items by name within a field.  Detect them before packing.
function First_Duplicate_Name_(const SrcDir_, Rel_, Filter_: SystemString): SystemString;
var
  files, names: TListPascalString;
  i: Integer;
  root, fn, path: SystemString;
  key: TPascalString;
begin
  Result := '';
  root := IncludeTrailingPathDelimiter(SrcDir_);
  if Rel_ <> '' then
      root := IncludeTrailingPathDelimiter(root + Rel_);
  files := Sorted_List_;
  names := TListPascalString.Create;
  try
    Walk_Files_(root, Filter_, 0, files);
    files.Sort;
    for i := 0 to files.Count - 1 do
      begin
        path := files[i];
        fn := ExtractFileName(path);
        key := LowerCase(fn);
        if names.IndexOf(key) >= 0 then
            Exit(fn);
        names.Add(key);
      end;
  finally
      DisposeObject(files);
      DisposeObject(names);
  end;
end;

// ---------------------------------------------------------------------------
// pack / unpack
// ---------------------------------------------------------------------------

function NLP_Pack_Build_(const SrcDir_, OutFile_: SystemString; const Filter_: SystemString = '*.*';
  Codec_: TSelectCompressionMethod = scmZLIB): Integer;
var
  dup: SystemString;
  bytes: Int64;
  n: Integer;
  raw, tmp: SystemString;
  fs: TCore_FileStream;
  ms: TMS64;
  t0: Cardinal;
  ok: Boolean;
begin
  Result := -1;
  if not DirectoryExists(SrcDir_) then
      Exit;
  dup := First_Duplicate_Name_(SrcDir_, '', Filter_);
  if dup <> '' then
      Exit;
  // The container is written even when the caller has not created its directory
  // yet: a pack build is a one-shot export, and failing on a missing parent
  // directory would be a trap, not a safety check.
  if ExtractFileDir(OutFile_) <> '' then
      ForceDirectories(ExtractFileDir(OutFile_));

  // The container itself is built exactly as before; compression happens around
  // it, on the finished file, so the item index stays readable by any Z tool and
  // one deflate stream can exploit repetition across file boundaries - which a
  // per-item codec cannot do on a dictionary whose files share vocabulary.
  raw := OutFile_ + '.raw.tmp';
  try
    if FileExists(raw) then
        SysUtils.DeleteFile(raw);
    try
      BatchImportPathToDBFile(IncludeTrailingPathDelimiter(SrcDir_), Filter_, raw);
    except
        Exit;
    end;
    if not FileExists(raw) then
        Exit;

    if Codec_ = scmNone then
      begin
        if FileExists(OutFile_) then
            SysUtils.DeleteFile(OutFile_);
        if not SysUtils.RenameFile(raw, OutFile_) then
            Exit;
      end
    else
      begin
        if FileExists(OutFile_) then
            SysUtils.DeleteFile(OutFile_);
        fs := TCore_FileStream.Create(OutFile_, fmCreate);
        try
          fs.WriteBuffer(NLP_Pack_Magic, SizeOf(NLP_Pack_Magic));
          ms := TMS64.Create;
          try
            ms.LoadFromFile(raw);
            ms.Position := 0;
            t0 := NLP_Tick_;
            ok := SelectCompressStream(Codec_, ms, fs);
            if ok then
                G_Stat.Extract_MS := NLP_Tick_ - t0;
          finally
              DisposeObject(ms);
          end;
          if not ok then
            begin
              fs.Free;
              fs := nil;
              SysUtils.DeleteFile(OutFile_);
              Exit;
            end;
        finally
            if fs <> nil then
                DisposeObject(fs);
        end;
      end;
  finally
      if FileExists(raw) then
        try
            SysUtils.DeleteFile(raw);
        except
        end;
  end;

  if not FileExists(OutFile_) then
      Exit;
  // Through a local, not Result: passing a function's Result variable as a
  // var parameter silently loses the written value on this compiler.
  n := 0;
  Measure_Dir_(SrcDir_, n, bytes);
  Result := n;
end;

function NLP_Pack_Is_Compressed_(const FileName_: SystemString): Boolean;
var
  fs: TCore_FileStream;
  mag: array [0 .. 7] of AnsiChar;
  n: Integer;
begin
  Result := False;
  if not FileExists(FileName_) then
      Exit;
  fs := TCore_FileStream.Create(FileName_, fmOpenRead or fmShareDenyWrite);
  try
    n := fs.Read(mag, SizeOf(mag));
    Result := (n = SizeOf(mag)) and CompareMem(@mag, @NLP_Pack_Magic, SizeOf(mag));
  finally
      DisposeObject(fs);
  end;
end;

// Reads the 8 byte magic plus the 1 byte method id at the head of a container and
// names the codec.  'none' means the head is not a magic, i.e. a bare container.
function Codec_Text_Of_Stream_(S: TCore_Stream): SystemString;
var
  mag: array [0 .. 7] of AnsiChar;
  b: Byte;
  scm: TSelectCompressionMethod;
  n: Int64;
  pos: Int64;
begin
  Result := 'none';
  pos := S.Position;
  try
    S.Position := 0;
    n := S.Read(mag, SizeOf(mag));
    if (n = SizeOf(mag)) and CompareMem(@mag, @NLP_Pack_Magic, SizeOf(mag)) then
      begin
        // Enums are four bytes wide by default here, so read into a byte and
        // cast: reading straight into the enum leaves three bytes of garbage and
        // every value comes out as 'unknown'.
        n := S.Read(b, 1);
        if n = 1 then
          begin
            scm := TSelectCompressionMethod(b);
            case scm of
              scmZLIB, scmZLIB_Fast, scmZLIB_Max: Result := 'zlib';
              scmDeflate: Result := 'deflate';
              scmBRRC: Result := 'brrc';
              scmLZ4: Result := 'lz4';
              scmSnappy_Pas: Result := 'snappy';
            else
                Result := 'unknown';
            end;
          end;
      end
    else if n >= 4 then
        Result := 'none'
    else
        Result := 'unknown';
  finally
      S.Position := pos;
  end;
end;

function NLP_Pack_Codec_Text_(const FileName_: SystemString): SystemString;
var
  fs: TCore_FileStream;
begin
  Result := 'none';
  if not FileExists(FileName_) then
      Exit;
  fs := TCore_FileStream.Create(FileName_, fmOpenRead or fmShareDenyWrite);
  try
    Result := Codec_Text_Of_Stream_(fs);
  finally
      DisposeObject(fs);
  end;
end;

function NLP_Pack_Embedded_Codec_Text_: SystemString;
var
  st: TCore_Stream;
begin
  Result := 'none';
  st := Open_Embedded_Stream_;
  if st = nil then
      Exit;
  try
      Result := Codec_Text_Of_Stream_(st);
  finally
      DisposeObject(st);
  end;
end;

// See the declaration in the interface: entry names are untrusted data.
function NLP_Pack_Safe_Name_(const Name_: SystemString): SystemString;
var
  i: Integer;
  seg_, part_: SystemString;
begin
  Result := '';
  seg_ := Name_;
  // 'C:x' / 'c:/x' name a device, not a relative path: drop the two characters
  // so the rest still lands under the destination instead of in a folder 'C'.
  if (Length(seg_) >= 2) and (seg_[2] = ':') then
      Delete(seg_, 1, 2);
  seg_ := StringReplace(seg_, '\', '/', [rfReplaceAll]);
  // Any other colon is illegal in a file name on Windows.
  seg_ := StringReplace(seg_, ':', '', [rfReplaceAll]);
  // Split on '/' without RTL string-list helpers: this is a byte character
  // that never appears inside a UTF-8 multibyte sequence.
  while seg_ <> '' do
    begin
      i := Pos('/', seg_);
      if i > 0 then
        begin
          part_ := Copy(seg_, 1, i - 1);
          Delete(seg_, 1, i);
        end
      else
        begin
          part_ := seg_;
          seg_ := '';
        end;
      // A control character in a file name is never legitimate here, and on
      // Windows some of them act as wildcards to the API.
      part_ := StringReplace(part_, #9, '', [rfReplaceAll]);
      part_ := StringReplace(part_, #10, '', [rfReplaceAll]);
      part_ := StringReplace(part_, #13, '', [rfReplaceAll]);
      part_ := Trim(part_);
      if (part_ = '') or (part_ = '.') or (part_ = '..') then
          continue;
      if Result = '' then
          Result := part_
      else
          Result := Result + PathDelim + part_;
    end;
end;

// Walk the container field by field and write every item out.  This replaces the
// library's ExtractDBToPath only so progress can be reported per file: the
// payload of a full pack is 171 files and half a gigabyte, and a window that
// says nothing for five seconds looks hung.
procedure Extract_Field_(dbEng: TObjectDataManager; AField: Int64; const ToDir_: SystemString;
  var Done_, Total_: Integer; Depth_: Integer = 0);
var
  itmSrHnd: Z.ZDB.TItemSearch;
  FieldSrHnd: Z.ZDB.TFieldSearch;
  itmHnd: TItemHandle;
  itmStream: TItemStream;
  fs: TCore_FileStream;
  fn: SystemString;
begin
  // Fields nest, and a crafted container can nest until the stack runs out.
  // Real packs are three levels deep; twelve is far past anything the format
  // uses, so deeper input is broken data rather than a deeper layout.
  if Depth_ > 12 then
    begin
      G_Last_Item_Error := 'field nesting deeper than 12, skipped';
      Exit;
    end;
  // The caller passes a field's directory; it does not exist yet on a cold cache.
  ForceDirectories(ToDir_);
  if dbEng.ItemFastFindFirst(AField, '*', itmSrHnd) then
    begin
      repeat
        try
          if not itmSrHnd.Name.Same(C_MD5_File) then
            begin
              // The name comes out of the container: sanitise it before it is
              // ever turned into a path, see NLP_Pack_Safe_Name_.
              fn := NLP_Pack_Safe_Name_(itmSrHnd.Name.Text);
              if (fn <> '') and dbEng.ItemFastOpen(itmSrHnd.HeaderPOS, itmHnd) then
                begin
                  fn := umlCombineFileName(ToDir_, fn).Text;
                  fs := TCore_FileStream.Create(fn, fmCreate);
                  itmStream := TItemStream.Create(dbEng, itmHnd);
                  try
                    fs.CopyFrom(itmStream, itmStream.Size);
                  finally
                      DisposeObject(itmStream);
                      DisposeObject(fs);
                  end;
                  Inc(Done_);
                  if Total_ > 0 then
                      G_Prog := 40 + (Done_ * 55) div Total_;
                  G_Prog_Text := Format('解包 %d/%d：%s', [Done_, Total_, itmSrHnd.Name.Text]);
                end;
            end;
        except
          on E: Exception do
              G_Last_Item_Error := E.ClassName + ': ' + E.Message;
        end;
      until not dbEng.ItemFastFindNext(itmSrHnd);
    end;

  if dbEng.FieldFastFindFirst(AField, '*', FieldSrHnd) then
    begin
      repeat
          fn := NLP_Pack_Safe_Name_(FieldSrHnd.Name.Text);
          if fn <> '' then
              Extract_Field_(dbEng, FieldSrHnd.HeaderPOS, umlCombineFileName(ToDir_, fn).Text, Done_, Total_,
              Depth_ + 1);
      until not dbEng.FieldFastFindNext(FieldSrHnd);
    end;
end;

function Count_Items_(dbEng: TObjectDataManager; AField: Int64; Depth_: Integer = 0): Integer;
var
  itmSrHnd: Z.ZDB.TItemSearch;
  FieldSrHnd: Z.ZDB.TFieldSearch;
begin
  Result := 0;
  if Depth_ > 12 then
      Exit;
  if dbEng.ItemFastFindFirst(AField, '*', itmSrHnd) then
    begin
      repeat
        if not itmSrHnd.Name.Same(C_MD5_File) then
            Inc(Result);
      until not dbEng.ItemFastFindNext(itmSrHnd);
    end;
  if dbEng.FieldFastFindFirst(AField, '*', FieldSrHnd) then
    begin
      repeat
          Inc(Result, Count_Items_(dbEng, FieldSrHnd.HeaderPOS, Depth_ + 1));
      until not dbEng.FieldFastFindNext(FieldSrHnd);
    end;
end;

// Open whatever the stream holds (compressed container with our magic, or a bare
// container written by an older tool) and unpack it into DestDir_.
function NLP_Pack_Extract_Stream_(S: TCore_Stream; const DestDir_: SystemString;
  var Files_: Integer; var Bytes_: Int64): Boolean;
var
  dbEng: TObjectDataManager;
  mag: array [0 .. 7] of AnsiChar;
  n: Integer;
  tmpFile: SystemString;
  fs: TCore_FileStream;
  done, total: Integer;
  compressed: Boolean;
begin
  Result := False;
  Files_ := 0;
  Bytes_ := 0;
  if (S = nil) or (S.Size <= 0) then
      Exit;
  ForceDirectories(DestDir_);
  S.Position := 0;
  n := S.Read(mag, SizeOf(mag));
  compressed := (n = SizeOf(mag)) and CompareMem(@mag, @NLP_Pack_Magic, SizeOf(mag));

  dbEng := nil;
  fs := nil;
  tmpFile := '';
  try
    if compressed then
      begin
        G_Prog := 2;
        G_Prog_Text := '解压数据包…';
        // Decompress to a temp file, not to memory: a full pack with raw\ is
        // half a gigabyte and has no business sitting in RAM just to be read.
        tmpFile := IncludeTrailingPathDelimiter(Temp_Dir_( )) + 'nlp_pack_read_' +
          NLP_Tick_Tag_ + '_' + IntToStr(Random(100000)) + '.zdb';
        fs := TCore_FileStream.Create(tmpFile, fmCreate);
        if not SelectDecompressStream(S, fs) then
            Exit;
        G_Prog := 40;
        G_Prog_Text := '解压完成，开始解包…';
        fs.Position := 0;
        dbEng := TObjectDataManager.CreateAsStream(fs, '', ObjectDataMarshal.ID, True, False, False);
      end
    else
      begin
        S.Position := 0;
        dbEng := TObjectDataManager.CreateAsStream(S, '', ObjectDataMarshal.ID, True, False, False);
      end;

    if dbEng.isAbort then
        Exit;
    // The engine's search helpers allocate their cursor state and expect the
    // caller to hold the engine lock, exactly as ExtractDBToPath does.
    LockObject(dbEng);
    try
      total := Count_Items_(dbEng, dbEng.RootField);
      done := 0;
      Extract_Field_(dbEng, dbEng.RootField, DestDir_, done, total);
    finally
        UnLockObject(dbEng);
    end;
    Result := True;
    G_Prog := 100;
    G_Prog_Text := Format('解包完成：%d 个文件', [done]);
    if G_Last_Item_Error <> '' then
        G_Prog_Text := G_Prog_Text + ' / ' + G_Last_Item_Error;
  finally
      if dbEng <> nil then
          DisposeObject(dbEng);
      if fs <> nil then
        begin
          DisposeObject(fs);
          try
              SysUtils.DeleteFile(tmpFile);
          except
          end;
        end;
      S.Position := 0;
  end;
  Measure_Dir_(DestDir_, Files_, Bytes_);
end;

function NLP_Pack_Extract_(const PackFile_, DestDir_: SystemString;
  var Files_: Integer; var Bytes_: Int64): Boolean;
var
  ms: TMemoryStream64;
  fs: TCore_FileStream;
  mag: array [0 .. 7] of AnsiChar;
  n: Integer;
  compressed: Boolean;
begin
  Result := False;
  Files_ := 0;
  Bytes_ := 0;
  if not FileExists(PackFile_) then
      Exit;

  // Peek the magic before loading: a compressed pack is streamed off the disk
  // instead of being pulled into memory first.
  fs := TCore_FileStream.Create(PackFile_, fmOpenRead or fmShareDenyWrite);
  try
    n := fs.Read(mag, SizeOf(mag));
    compressed := (n = SizeOf(mag)) and CompareMem(@mag, @NLP_Pack_Magic, SizeOf(mag));
    fs.Position := 0;
    if compressed then
        Result := NLP_Pack_Extract_Stream_(fs, DestDir_, Files_, Bytes_);
  finally
      DisposeObject(fs);
  end;
  if compressed then
      Exit;

  ms := TMemoryStream64.Create;
  try
    ms.LoadFromFile(PackFile_);
    Result := NLP_Pack_Extract_Stream_(ms, DestDir_, Files_, Bytes_);
  finally
      DisposeObject(ms);
  end;
end;

function NLP_Pack_Self_Test_(const SrcDir_, PackFile_: SystemString;
  const Filter_: SystemString = '*.*'): Integer;
var
  src, dst: TListPascalString;
  tmpDir: SystemString;
  i, files: Integer;
  bytes: Int64;
begin
  Result := -1;
  if not FileExists(PackFile_) then
      Exit;
  tmpDir := IncludeTrailingPathDelimiter(Temp_Dir_( )) + 'nlp_pack_verify_' +
    NLP_Tick_Tag_ + '_' + IntToStr(MT19937Rand32(1000000));
  src := TListPascalString.Create;
  dst := TListPascalString.Create;
  try
    Collect_Manifest_(SrcDir_, '', Filter_, src);
    if not NLP_Pack_Extract_(PackFile_, tmpDir, files, bytes) then
        Exit;
    Collect_Manifest_(tmpDir, '', Filter_, dst);
    if src.Count <> dst.Count then
        Exit;
    src.Sort;
    dst.Sort;
    for i := 0 to src.Count - 1 do
        if src[i] <> dst[i] then
            Exit;
    Result := files;
  finally
      DisposeObject(src);
      DisposeObject(dst);
      // leave the scratch tree behind on mismatch, delete it on success
      if Result >= 0 then
        try
            Delete_Tree_(tmpDir);
        except
        end;
  end;
end;

// ---------------------------------------------------------------------------
// embedded resource
// ---------------------------------------------------------------------------

// Opens the linked RCDATA pack, or nil when the binary carries none.  The
// resource directory lives in the PE image, so only a Windows executable has
// this slot; a Linux/FreeBSD build answers nil and its data root comes from a
// directory or a pack file instead.
function Open_Embedded_Stream_: TCore_Stream;
begin
  Result := nil;
  {$IFDEF MSWINDOWS}
  try
      Result := TCore_ResourceStream.Create(HInstance, NLP_Pack_Resource_Name, NLP_RT_RCDATA);
  except
      Result := nil;
  end;
  {$ENDIF}
end;

function NLP_Pack_Embedded_Exists_: Boolean;
var
  st: TCore_Stream;
begin
  st := Open_Embedded_Stream_;
  Result := (st <> nil) and (st.Size > 0);
  DisposeObject(st);
end;

function NLP_Pack_Embedded_Key_: SystemString;
var
  st: TCore_Stream;
  buf: PByte;
  n: NativeInt;
  h: Cardinal;
begin
  if G_Key_Cached then
      Exit(G_Key);
  G_Key_Cached := True;
  G_Key := '';
  st := Open_Embedded_Stream_;
  if st = nil then
      Exit;
  try
      n := st.Size;
      if n <= 0 then
          Exit;
      buf := GetMemory(n);
      try
        st.ReadBuffer(buf^, n);
        h := FNV1a_(buf^, n);
      finally
          FreeMemory(buf);
      end;
      G_Key := IntToStr(n) + '-' + IntToHex(h, 8);
  finally
      DisposeObject(st);
  end;
  Result := G_Key;
end;

function NLP_Pack_Default_Cache_Dir_: SystemString;
begin
  Result := Cache_Dir_Of_('');
end;

procedure NLP_Pack_Measure_(const Dir_: SystemString; var Files_: Integer; var Bytes_: Int64);
begin
  Measure_Dir_(Dir_, Files_, Bytes_);
end;

// ---------------------------------------------------------------------------
// boot
// ---------------------------------------------------------------------------

// A container is opened either from a resource or from a file.  Everything after
// the bytes arrive is identical, so the two differ only in this callback.
type
  TExtract_Func = function(const TmpDir_: SystemString; var Files_: Integer; var Bytes_: Int64): Boolean;

var
  G_Pack_File: SystemString;   // the file the callback above unpacks

function Kind_Usable_(K: TNLP_Boot_Kind): Boolean;
begin
  Result := K in [bkEmbedded_Extract, bkEmbedded_Cache, bkExternal,
    bkPackFile_Extract, bkPackFile_Cache, bkDirectory];
end;

function Cache_Valid_(const Dir_, Key_: SystemString): Boolean;
var
  sl: TListPascalString;
  line_: SystemString;
begin
  Result := False;
  if not DirectoryExists(Dir_) then
      Exit;
  if not FileExists(IncludeTrailingPathDelimiter(Dir_) + NLP_Pack_Marker_Name) then
      Exit;
  sl := TListPascalString.Create;
  try
    sl.LoadFromFile(IncludeTrailingPathDelimiter(Dir_) + NLP_Pack_Marker_Name);
    if sl.Count > 0 then
      begin
        line_ := sl[0];
        Result := Trim(line_) = Key_;
      end;
  finally
      DisposeObject(sl);
  end;
  // The marker alone is not enough: the tree has to look like a data root.
  if Result then
      Result := DirectoryExists(Dir_ + '\lexicon');
end;

procedure Write_Marker_(const Dir_, Key_: SystemString);
var
  sl: TListPascalString;
begin
  sl := TListPascalString.Create;
  try
    sl.Add(Key_);
    sl.Add('files=' + IntToStr(G_Stat.Files));
    sl.Add('bytes=' + IntToStr(G_Stat.Bytes));
    sl.Add('built=' + DateTimeToStr(Now));
    sl.SaveToFile(IncludeTrailingPathDelimiter(Dir_) + NLP_Pack_Marker_Name);
  finally
      DisposeObject(sl);
  end;
end;

function Extract_From_File_(const TmpDir_: SystemString; var Files_: Integer; var Bytes_: Int64): Boolean;
begin
  Result := NLP_Pack_Extract_(G_Pack_File, TmpDir_, Files_, Bytes_);
end;

function Extract_From_Resource_(const TmpDir_: SystemString; var Files_: Integer; var Bytes_: Int64): Boolean;
var
  st: TCore_Stream;
  ms: TMemoryStream64;
begin
  st := Open_Embedded_Stream_;
  if st = nil then
      Exit(False);
  ms := TMemoryStream64.Create;
  try
    ms.CopyFrom(st, st.Size);
    Result := NLP_Pack_Extract_Stream_(ms, TmpDir_, Files_, Bytes_);
  finally
      DisposeObject(ms);
      DisposeObject(st);
  end;
end;

// Shared body for both container sources: a valid cache is used as is, otherwise
// the pack is unpacked into '<dir>.tmp' and renamed, so a killed process never
// leaves behind a tree that looks complete.
function Boot_From_Container_(const Key_, Cache_Dir_: SystemString; Pack_Bytes_: Int64;
  Extract_: TExtract_Func; K_Extract, K_Cache, K_Missing: TNLP_Boot_Kind): Boolean;
var
  dir, tmp: SystemString;
  t0: Cardinal;
  files: Integer;
  bytes: Int64;
begin
  Result := False;
  G_Stat.Pack_Key := Key_;
  G_Stat.Pack_Bytes := Pack_Bytes_;
  if Key_ = '' then
    begin
      G_Stat.Kind := K_Missing;
      G_Stat.Error := 'container key empty';
      Exit;
    end;

  dir := IncludeTrailingPathDelimiter(Cache_Dir_Of_(Cache_Dir_)) + Key_;
  G_Stat.Cache_Dir := dir;

  if Cache_Valid_(dir, Key_) then
    begin
      G_Stat.Kind := K_Cache;
      G_Stat.Data_Root := dir;
      G_Prog := 100;
      G_Prog_Text := '缓存命中，无需解包';
      NLP_SetDataRoot_(dir);
      Measure_Dir_(dir, G_Stat.Files, G_Stat.Bytes);
      Exit(True);
    end;

  t0 := NLP_Tick_;
  tmp := dir + '.tmp';
  try
    if DirectoryExists(tmp) then
        Delete_Tree_(tmp);
  except
  end;

  try
    try
      if not Extract_(tmp, files, bytes) then
          raise Exception.Create('unpack failed');
      G_Stat.Files := files;
      G_Stat.Bytes := bytes;
      Write_Marker_(tmp, Key_);
      if DirectoryExists(dir) then
          Delete_Tree_(dir);
      if not RenameFile(tmp, dir) then
          raise Exception.Create('rename failed: ' + tmp);
      G_Stat.Kind := K_Extract;
      G_Stat.Extract_MS := NLP_Tick_ - t0;
      G_Stat.Data_Root := dir;
      NLP_SetDataRoot_(dir);
      Result := True;
    except
      on E: Exception do
        begin
          G_Stat.Kind := K_Missing;
          G_Stat.Error := E.Message;
        end;
    end;
  finally
    if DirectoryExists(tmp) then
      try
          Delete_Tree_(tmp);
      except
      end;
  end;
end;

// A directory is used where it is: no copy, no cache, no marker.  Only the
// existence is checked, so a wrong path fails here instead of at the first table
// load, halfway through start-up.
function Boot_From_Directory_(const Dir_: SystemString): Boolean;
begin
  if not DirectoryExists(Dir_) then
    begin
      G_Stat.Kind := bkNone;
      G_Stat.Error := 'directory not found: ' + Dir_;
      Exit(False);
    end;
  NLP_SetDataRoot_(Dir_);
  G_Stat.Kind := bkDirectory;
  G_Stat.Data_Root := NLP_DataRoot_.Text;
  G_Prog := 100;
  G_Prog_Text := '直接使用目录，无需解包';
  Measure_Dir_(G_Stat.Data_Root, G_Stat.Files, G_Stat.Bytes);
  Result := True;
end;

function NLP_Pack_File_Key_(const FileName_: SystemString): SystemString;
var
  fs: TCore_FileStream;
  buf: PByte;
  n, chunk: Integer;
  h: Cardinal;
  total: Int64;
  p: PByte;
  i: Integer;
begin
  Result := '';
  if not FileExists(FileName_) then
      Exit;
  h := 2166136261;
  total := 0;
  fs := TCore_FileStream.Create(FileName_, fmOpenRead or fmShareDenyWrite);
  try
    chunk := 1024 * 1024;
    buf := GetMemory(chunk);
    try
      repeat
        n := fs.Read(buf^, chunk);
        if n <= 0 then
            Break;
        // One running hash over the whole file, not one per chunk: the same
        // content has to yield the same key whatever the read sizes were.
        p := buf;
        for i := 0 to n - 1 do
          begin
            h := h xor p^;
            h := h * 16777619;
            Inc(p);
          end;
        Inc(total, n);
      until False;
    finally
        FreeMemory(buf);
    end;
  finally
      DisposeObject(fs);
  end;
  if total <= 0 then
      Exit;
  Result := IntToStr(total) + '-' + IntToHex(h, 8);
end;

function NLP_Data_Source_Text_(S: TNLP_Data_Source): SystemString;
begin
  case S of
    dsPackFile: Result := 'pack-file';
    dsEmbedded: Result := 'embedded';
    dsDirectory: Result := 'directory';
  else
      Result := 'auto';
  end;
end;

function Switch_Value_(const Tok_, Name_: SystemString; var Value_: SystemString): Boolean;
begin
  Result := False;
  if Pos('--' + Name_ + '=', Tok_) = 1 then
    begin
      Value_ := Copy(Tok_, Length(Name_) + 4, MaxInt);
      Result := True;
    end;
end;

// Split a command line into tokens, honouring double quotes around a path with
// spaces.  No escaping beyond that: the switches only ever carry file names.
procedure Tokenize_Cmd_(const Cmd_: SystemString; L: TListPascalString);
var
  i, n: Integer;
  cur: SystemString;
  q: Boolean;
  c: Char;
begin
  L.Clear;
  cur := '';
  q := False;
  n := Length(Cmd_);
  for i := 1 to n do
    begin
      c := Cmd_[i];
      if c = '"' then
          q := not q
      else if ((c = ' ') or (c = #9)) and not q then
        begin
          if cur <> '' then
            begin
              L.Add(cur);
              cur := '';
            end;
        end
      else
          cur := cur + c;
    end;
  if cur <> '' then
      L.Add(cur);
end;

function NLP_Switch_Parse_(const Cmd_: SystemString; var Source_: TNLP_Data_Source;
  var Arg_, Cache_Dir_: SystemString): Boolean;
var
  L: TListPascalString;
  i: Integer;
  tok, v: SystemString;
begin
  Source_ := dsAuto;
  Arg_ := '';
  Cache_Dir_ := '';
  Result := False;
  L := TListPascalString.Create;
  try
    Tokenize_Cmd_(Cmd_, L);
    i := 0;
    while i < L.Count do
      begin
        tok := L[i];
        if Switch_Value_(tok, 'nlp-data', v) then
          begin
            Source_ := dsDirectory;
            Arg_ := v;
            Result := True;
          end
        else if Switch_Value_(tok, 'nlp-pack', v) then
          begin
            Source_ := dsPackFile;
            Arg_ := v;
            Result := True;
          end
        else if Switch_Value_(tok, 'nlp-cache', v) then
            Cache_Dir_ := v
        else if tok = '--nlp-embed' then
          begin
            Source_ := dsEmbedded;
            Arg_ := '';
            Result := True;
          end
        else if (tok = '--nlp-data') or (tok = '--nlp-pack') or (tok = '--nlp-cache') then
          begin
            if i + 1 < L.Count then
              begin
                Inc(i);
                if tok = '--nlp-cache' then
                    Cache_Dir_ := L[i]
                else
                  begin
                    if tok = '--nlp-data' then
                        Source_ := dsDirectory
                    else
                        Source_ := dsPackFile;
                    Arg_ := L[i];
                    Result := True;
                  end;
              end;
          end;
        Inc(i);
      end;
  finally
      DisposeObject(L);
  end;
end;

function NLP_Boot_Ex_(Source_: TNLP_Data_Source; const Arg_: SystemString;
  const Cache_Dir_: SystemString): Boolean;
var
  key: SystemString;
begin
  Result := False;
  // A usable earlier boot is reused as is.  A failed one must not latch: the
  // pack may have been copied into place a second later, and a program that
  // never got data should be able to try again.
  if G_Booted and Kind_Usable_(G_Stat.Kind) then
      Exit(True);

  FillPtr(@G_Stat, SizeOf(G_Stat), 0);
  G_Stat.Source := Source_;
  G_Stat.Arg := Arg_;
  G_Booted := True;

  case Source_ of
    dsDirectory:
      Result := Boot_From_Directory_(Arg_);
    dsPackFile:
      begin
        if not FileExists(Arg_) then
          begin
            G_Stat.Kind := bkPackFile_Missing;
            G_Stat.Error := 'container not found: ' + Arg_;
            Exit;
          end;
        G_Pack_File := Arg_;
        key := NLP_Pack_File_Key_(Arg_);
        if key = '' then
          begin
            G_Stat.Kind := bkPackFile_Missing;
            G_Stat.Error := 'container unreadable: ' + Arg_;
            Exit;
          end;
        G_Stat.Codec := NLP_Pack_Codec_Text_(Arg_);
        Result := Boot_From_Container_(key, Cache_Dir_, File_Size_(Arg_),
          @Extract_From_File_, bkPackFile_Extract, bkPackFile_Cache, bkPackFile_Missing);
      end;
    dsEmbedded:
      begin
        key := NLP_Pack_Embedded_Key_;
        if key = '' then
          begin
            G_Stat.Kind := bkEmbedded_Missing;
            G_Stat.Error := 'no ' + NLP_Pack_Resource_Name + ' resource in this exe';
            Exit;
          end;
        G_Stat.Codec := NLP_Pack_Embedded_Codec_Text_;
        Result := Boot_From_Container_(key, Cache_Dir_,
          StrToInt64Def(Copy(key, 1, Pos('-', key) - 1), 0),
          @Extract_From_Resource_, bkEmbedded_Extract, bkEmbedded_Cache, bkEmbedded_Missing);
      end;
  else
      G_Stat.Kind := bkNone;
  end;
end;

// The command line as one string.  GetCommandLineW is Windows-only, and the
// POSIX and mobile RTLs do not export it, so the switch parser is fed the same
// text rebuilt from ParamStr.  Argument order and spacing are preserved closely
// enough for the '--nlp-xxx=...' scanner this feeds.
function NLP_Cmd_Line_: SystemString;
var
  i: Integer;
begin
  Result := ParamStr(0);
  for i := 1 to ParamCount do
      Result := Result + ' ' + ParamStr(i);
end;

// dsAuto: a switch on the command line wins, then the embedded pack, then the
// on-disk search Z.NLP.Env has always done.  That order is why adding this unit
// to an old program changes nothing until a pack or a switch shows up.
function Boot_Auto_(const Cache_Dir_: SystemString): Boolean;
var
  src: TNLP_Data_Source;
  arg, cdir: SystemString;
begin
  src := dsAuto;
  cdir := '';
  if NLP_Switch_Parse_(NLP_Cmd_Line_, src, arg, cdir) and (src <> dsAuto) then
    begin
      if Cache_Dir_ <> '' then
          cdir := Cache_Dir_;
      Exit(NLP_Boot_Ex_(src, arg, cdir));
    end;

  if NLP_Pack_Embedded_Exists_ then
      Exit(NLP_Boot_Ex_(dsEmbedded, '', Cache_Dir_));

  FillPtr(@G_Stat, SizeOf(G_Stat), 0);
  G_Stat.Source := dsAuto;
  G_Booted := True;
  G_Stat.Data_Root := NLP_DataRoot_.Text;
  if DirectoryExists(G_Stat.Data_Root) then
      G_Stat.Kind := bkExternal
  else
      G_Stat.Kind := bkNone;
  Measure_Dir_(G_Stat.Data_Root, G_Stat.Files, G_Stat.Bytes);
  Result := G_Stat.Kind = bkExternal;
end;

function NLP_Boot_(const Cache_Dir_: SystemString = ''): Boolean;
begin
  if G_Booted and Kind_Usable_(G_Stat.Kind) then
      Exit(True);
  Result := Boot_Auto_(Cache_Dir_);
end;

function NLP_Boot_Stat_: TNLP_Boot_Stat;
begin
  Result := G_Stat;
end;

procedure NLP_Boot_Forget_;
begin
  G_Booted := False;
  FillPtr(@G_Stat, SizeOf(G_Stat), 0);
end;

function Text_Of_Bytes_(B: Int64): SystemString;
begin
  if B >= 1024 * 1024 then
      Result := Format('%.1f MB', [B / (1024 * 1024)])
  else if B >= 1024 then
      Result := Format('%.1f KB', [B / 1024])
  else
      Result := IntToStr(B) + ' B';
end;

// staged bytes / pack bytes, 1.00 for a bare container.
function Ratio_Of_(Pack_Bytes_, Staged_Bytes_: Int64): Double;
begin
  if Pack_Bytes_ > 0 then
      Result := Staged_Bytes_ / Pack_Bytes_
  else
      Result := 1;
end;

function NLP_Boot_Banner_: SystemString;
var
  s: TNLP_Boot_Stat;
begin
  s := G_Stat;
  case s.Kind of
    bkEmbedded_Extract:
      Result := Format('data: embedded pack %s (%s, %.2fx) -> unpacked %d files / %s in %d ms -> %s',
        [Text_Of_Bytes_(s.Pack_Bytes), s.Codec, Ratio_Of_(s.Pack_Bytes, s.Bytes), s.Files,
        Text_Of_Bytes_(s.Bytes), s.Extract_MS, s.Data_Root]);
    bkEmbedded_Cache:
      Result := Format('data: embedded pack %s (%s, %.2fx) -> cache hit %d files / %s -> %s',
        [Text_Of_Bytes_(s.Pack_Bytes), s.Codec, Ratio_Of_(s.Pack_Bytes, s.Bytes), s.Files,
        Text_Of_Bytes_(s.Bytes), s.Data_Root]);
    bkEmbedded_Missing:
      Result := 'data: embedded pack unusable (' + s.Error + ')';
    bkPackFile_Extract:
      Result := Format('data: pack file %s %s (%s, %.2fx) -> unpacked %d files / %s in %d ms -> %s',
        [ExtractFileName(s.Arg), Text_Of_Bytes_(s.Pack_Bytes), s.Codec, Ratio_Of_(s.Pack_Bytes, s.Bytes),
        s.Files, Text_Of_Bytes_(s.Bytes), s.Extract_MS, s.Data_Root]);
    bkPackFile_Cache:
      Result := Format('data: pack file %s %s -> cache hit %d files / %s -> %s',
        [ExtractFileName(s.Arg), Text_Of_Bytes_(s.Pack_Bytes), s.Files, Text_Of_Bytes_(s.Bytes), s.Data_Root]);
    bkPackFile_Missing:
      Result := 'data: pack file unusable (' + s.Error + ')';
    bkDirectory:
      Result := Format('data: directory %s (%d files / %s, used in place)',
        [s.Data_Root, s.Files, Text_Of_Bytes_(s.Bytes)]);
    bkExternal:
      Result := Format('data: on disk %d files / %s -> %s',
        [s.Files, Text_Of_Bytes_(s.Bytes), s.Data_Root]);
  else
      Result := 'data: not found';
  end;
end;

function Status_: SystemString;
begin
  Result := NLP_Boot_Banner_;
end;

// ---------------------------------------------------------------------------
// progress and background unpack
// ---------------------------------------------------------------------------

function NLP_Boot_Progress_: Integer;
begin
  Result := G_Prog;
end;

function NLP_Boot_Progress_Text_: SystemString;
begin
  Result := G_Prog_Text;
end;


// One background boot task.  It runs on the Z.Core compute thread pool through
// TCompute.RunM, which keeps the thread lifecycle inside the Z threading system
// instead of creating a raw TThread.  The main thread must not touch the
// pipeline until NLP_Boot_Wait_ returns: the unpack writes real files under the
// cache directory and the data root is switched at the very end.
type
  TNLP_Boot_Task = class(TCore_Object_Intermediate)
private
  FSource: TNLP_Data_Source;
  FArg: SystemString;
  FCache: SystemString;
  FResult: Boolean;
  FDone: TAtomBool;
public
  constructor Create(Source_: TNLP_Data_Source; const Arg_, Cache_: SystemString);
  destructor Destroy; override;
  procedure Run(ThSender: TCompute);
  function Get_Done: Boolean;
  property Done: Boolean read Get_Done;
  property Boot_Result: Boolean read FResult;
end;

constructor TNLP_Boot_Task.Create(Source_: TNLP_Data_Source; const Arg_, Cache_: SystemString);
begin
  inherited Create;
  FSource := Source_;
  FArg := Arg_;
  FCache := Cache_;
  FResult := False;
  FDone := TAtomBool.Create(False);
end;

destructor TNLP_Boot_Task.Destroy;
begin
  DisposeObject(FDone);
  inherited Destroy;
end;

function TNLP_Boot_Task.Get_Done: Boolean;
begin
  Result := FDone.V;
end;

procedure TNLP_Boot_Task.Run(ThSender: TCompute);
begin
  try
      FResult := NLP_Boot_Ex_(FSource, FArg, FCache);
  except
      on E: Core_Exception do
        begin
          G_Stat.Kind := bkNone;
          G_Stat.Error := E.Message;
          FResult := False;
        end;
  end;
  FDone.V := True;
end;

procedure NLP_Boot_Begin_(Source_: TNLP_Data_Source; const Arg_, Cache_Dir_: SystemString);
var
  Task: TNLP_Boot_Task;
begin
  if G_Async <> nil then
      Exit;
  G_Prog := 0;
  G_Prog_Text := '准备数据…';
  Task := TNLP_Boot_Task.Create(Source_, Arg_, Cache_Dir_);
  G_Async := Task;
  TCompute.RunM(nil, Task, Task.Run);
end;

// Background boot with the same source choice NLP_Boot_ makes: a switch on the
// command line, then the embedded pack, then the on-disk search.
procedure NLP_Boot_Begin_Auto_(const Cache_Dir_: SystemString);
var
  src: TNLP_Data_Source;
  arg, cdir: SystemString;
begin
  src := dsAuto;
  cdir := '';
  if NLP_Switch_Parse_(NLP_Cmd_Line_, src, arg, cdir) and (src <> dsAuto) then
    begin
      if Cache_Dir_ <> '' then
          cdir := Cache_Dir_;
      NLP_Boot_Begin_(src, arg, cdir);
      Exit;
    end;
  if NLP_Pack_Embedded_Exists_ then
    begin
      NLP_Boot_Begin_(dsEmbedded, '', Cache_Dir_);
      Exit;
    end;
  // No pack anywhere: nothing to wait for, the on-disk search runs immediately.
  NLP_Boot_Ex_(dsAuto, '', Cache_Dir_);
  G_Prog := 100;
  G_Prog_Text := '没有内嵌包，改用磁盘上的数据';
end;

function NLP_Boot_Wait_: Boolean;
var
  Task: TNLP_Boot_Task;
begin
  if G_Async = nil then
      Exit(G_Booted and Kind_Usable_(G_Stat.Kind));
  Task := TNLP_Boot_Task(G_Async);
  while not Task.Done do
      TCompute.Sleep(1);
  Result := Task.Boot_Result;
  G_Async := nil;
  DisposeObject(Task);
end;

function NLP_Boot_Busy_: Boolean;
begin
  // A finished-but-not-yet-reaped task is not busy: the worker sets its return
  // value and then Done, so a caller polling this would otherwise spin forever
  // after the unpack is done and never reach NLP_Boot_Wait_.
  Result := (G_Async <> nil) and not TNLP_Boot_Task(G_Async).Done;
end;

initialization
  MT19937Randomize;
  FillPtr(@G_Stat, SizeOf(G_Stat), 0);
  G_Prog := 0;
  G_Async := nil;

end.
