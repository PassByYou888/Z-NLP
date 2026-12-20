{ ****************************************************************************** }
{ * NLP Corpus and Lexicon                                                     * }
{ *                                                                            * }
{ * Two jobs:                                                                  * }
{ *   1. TNLP_Lexicon - read, deduplicate, store and merge word lists.  Word    * }
{ *      keys are the UTF-8 bytes of the word, identical to what the Z.GBK      * }
{ *      dictionaries use, so a merged lexicon is usable by the tokenizer.      * }
{ *   2. TNLP_Corpus  - read training documents from text files, either one     * }
{ *      document per line or one document per file.                            * }
{ *                                                                            * }
{ * Merging into bigWordDict is the important part: the tokenizer performs the  * }
{ * maximal forward match against that global dictionary, so any word added     * }
{ * here immediately changes how text is segmented.                            * }
{ ****************************************************************************** }
unit Z.NLP.Corpus;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}

interface

uses Z.Status, Z.Core, Z.PascalStrings, Z.UPascalStrings, Z.MemoryStream,
  Z.ListEngine, Z.TextDataEngine, Z.UnicodeMixedLib, Z.NLP.Tables;

type
  // A set of words.  Order is not preserved (the backing store is a hash table);
  // a word is added once and duplicates are reported through Skipped.
  TNLP_Lexicon = class(TCore_Object_Intermediate)
  private
    // Typed byte-keyed set (Z.NLP.Tables) instead of the legacy THashList: the
    // key never passes through the system code page and no Variant is created.
    FWords: TNLP_WordSet;
    FAdded: Integer;     // words newly added by the last Load* call
    FSkipped: Integer;   // words rejected by the last Load* call
    function ImportLine_(const Line_: TUPascalString): Boolean;
  public
    constructor Create;
    destructor Destroy; override;

    procedure Clear_;
    // Returns False for an empty word or for a word already present.
    function Add_(const Word_: TUPascalString): Boolean;
    function Contains_(const Word_: TUPascalString): Boolean;
    function Count_: Integer;

    // One word per list file: blank lines and lines starting with '#', '//' or
    // ';' are ignored, and only the first whitespace separated field is used,
    // so "word<TAB>frequency" style lists load as well.
    function LoadFile_(const FileName: SystemString): Integer;
    // Load every matching file of a directory (Mask_ such as '*.txt').
    function LoadDir_(const Dir_, Mask_: SystemString): Integer;
    function SaveFile_(const FileName: SystemString): Boolean;
    function ToList_(const Output: TListPascalString): Integer;

    // Merge into any word dictionary (keys must be SystemString of UTF-8 bytes).
    function MergeInto_(const Dict: THashList): Integer;
    // Merge into the global bigWordDict used by Z.GBKBig and the tokenizer.
    function MergeIntoBigWord_: Integer;

    property Added: Integer read FAdded;
    property Skipped: Integer read FSkipped;
  end;

  // Document reader.  A "document" is one training sample, the unit expected by
  // TF-IDF and Bayes; it is returned as a UTF-8 byte string list entry.
  TNLP_Corpus = class(TCore_Object_Intermediate)
  public
    // Each non-empty, non-comment line becomes one document; trailing CR/LF
    // characters and surrounding spaces are removed.
    // The documents are APPENDED to Docs, never replacing earlier content --
    // LoadDirEachFile_ accumulates over files that way.  A caller that wants a
    // single file has to clear the list first, otherwise it silently reads old
    // documents together with the new ones (a bug that once made a test sample
    // training documents as its "test" set).
    function LoadLines_(const FileName: SystemString; const Docs: TListPascalString): Integer;
    // Each file becomes one document, its lines joined by a space.
    function LoadDirEachFile_(const Dir_, Mask_: SystemString; const Docs: TListPascalString): Integer;
  end;

  // Domain table reader.  The THUOCL style table is "word<TAB>tag"; until now the
  // tag was dropped by every loader, which made the 330k word domain table dead
  // data.  This class keeps the tag so callers can ask what domain a word belongs
  // to, e.g. to give a classifier a domain prior.
  TNLP_DomainMap = class(TCore_Object_Intermediate)
  private
    FMap: TNLP_TextMap;          // word -> tag
    FTagCount: TNLP_CountMap;    // tag -> number of words
  public
    constructor Create;
    destructor Destroy; override;
    procedure Clear_;
    // Returns the number of words read; lines without a tag are skipped.
    // With Override_ the file may re-tag a word the table already knows: the
    // base THUOCL table is coarse (LAW / CAIJING / IT), while an extension
    // table is a deliberate refinement, so the last writer wins.  Overridden
    // words still count in the returned total.
    function LoadFile_(const FileName: SystemString; const Override_: Boolean = False): Integer;
    // Empty string when the word is unknown.
    function TagOf_(const Word_: TPascalString): TPascalString;
    function Count_: Integer;
    function TagCount_: Integer;
    // "TAG<TAB>words" for every tag, useful for reporting coverage.
    procedure TagSummary_(const Lines: TListPascalString);
  end;

// ---------------------------------------------------------------------------
// corpus loading: one file, a directory tree, or the built-in data root
// ---------------------------------------------------------------------------
//
// A corpus in the wild arrives in three shapes, and after loading all three must
// look identical: same text, same document sequence, same UTF-8 bytes in memory.
// So every path below ends in one decoder, which decides from the bytes and never
// from the file name or the platform code page:
//
//   * UTF-8   - with or without BOM;
//   * UTF-16  - LE or BE, detected by its BOM;
//   * GBK     - Windows only.  On unix there is no table to convert it with, so
//               such a file is reported as failed instead of being mangled into
//               half-valid UTF-8 that would poison every downstream table.
//
// Directory loading collects the file list first and sorts it by name, because
// FindFirst order is whatever the file system feels like: an unsorted walk gives
// different document order on Windows, Linux and FreeBSD, and document order is
// visible in TF-IDF weights and in Bayes priors.
//
// Documents are APPENDED, never replaced, exactly like the older Load* calls.

type
  TNLP_Load_Kind = (lkFile, lkDir, lkBuiltIn);

  TNLP_Load_Options = record
    Mask: SystemString;       // '*.txt;*.md', '' accepts every file
    Recursive: Boolean;       // walk sub directories
    File_Per_Doc: Boolean;    // one document per file, its lines joined by a space
    Max_Files: Integer;       // stop after this many candidate files
    Max_File_Bytes: Int64;    // refuse a single file larger than this
    Max_Depth: Integer;       // directory recursion limit
    Keep_Comments: Boolean;   // keep '#', ';', '//' lines as documents
  end;

  // Everything a caller needs to show in a status bar or assert in a test.
  TNLP_Load_Stat = record
    Kind: TNLP_Load_Kind;
    Root: SystemString;       // file, directory or data root actually used
    Examined: Integer;        // candidate files seen (after the mask)
    Loaded: Integer;          // files decoded and parsed
    Skipped: Integer;         // empty files, binary content, blank/comment lines
    Failed: Integer;          // unreadable, too large, bad encoding
    Lines: Integer;           // documents handed to the caller
    Bytes: Int64;             // bytes read from disk
    Truncated: Boolean;       // stopped at Max_Files or Max_Depth
    Error: SystemString;      // first few problems, '; ' joined
  end;

function NLP_Load_Options_Default_: TNLP_Load_Options;
procedure NLP_Load_Stat_Clear_(var Stat_: TNLP_Load_Stat);

// Decode one buffer to lines.  This is the primitive every other loader uses,
// and the only place that knows about encodings.  Lines_ receives the raw lines
// (no filtering); Stat_ gets Bytes and, when decoding failed, Failed + Error.
function NLP_Load_Text_(const FileName_: SystemString; const Lines_: TListPascalString;
  var Stat_: TNLP_Load_Stat): Boolean;

// Decode bytes that came from somewhere else (an embedded resource, a socket,
// a database blob) with the same rules as a file on disk.
function NLP_Load_Bytes_(const Data_: TBytes; const Lines_: TListPascalString;
  var Stat_: TNLP_Load_Stat; const Source_Name_: SystemString = ''): Boolean;

// One file, one document per line (File_Per_Doc False) or one document for the
// whole file (True).  Returns the number of documents added to Docs_.
function NLP_Load_Docs_(const FileName_: SystemString; const Docs_: TListPascalString;
  const Opt_: TNLP_Load_Options; var Stat_: TNLP_Load_Stat): Integer;

// Every file of a directory tree, in ordinal name order.
function NLP_Load_Dir_(const Dir_: SystemString; const Docs_: TListPascalString;
  const Opt_: TNLP_Load_Options; var Stat_: TNLP_Load_Stat): Integer;

// The same, but the directory comes from the built-in data root (the embedded
// pack unpacked by NLP_Boot_, a pack file, or a plain directory chosen there),
// so an application that ships its corpus inside the exe loads it with the same
// call as one that keeps the corpus on disk.
function NLP_Load_From_Root_(const SubDir_: SystemString; const Docs_: TListPascalString;
  const Opt_: TNLP_Load_Options; var Stat_: TNLP_Load_Stat): Integer;

// Dispatch on Kind_: Arg_ is the file, the directory, or the sub directory of
// the data root ('' = the root itself).
function NLP_Load_Source_(Kind_: TNLP_Load_Kind; const Arg_: SystemString;
  const Docs_: TListPascalString; const Opt_: TNLP_Load_Options;
  var Stat_: TNLP_Load_Stat): Integer;

// 'file: 3 files, 91 lines, 0 failed, 24 KB' for a status bar.
function NLP_Load_Stat_Text_(const Stat_: TNLP_Load_Stat): SystemString;

// '*.txt;*.md' style test against a bare file name, ASCII case folded.  Exposed
// because the pack builder has to agree with the loader on what a mask means.
function NLP_Mask_Match_(const Name_, Mask_: SystemString): Boolean;

// Write every entry as its raw UTF-8 bytes plus CRLF.  The generic list writer
// of Z.ListEngine is now byte exact as well; this helper exists for callers that
// want an explicit, self-contained implementation.
procedure NLP_WriteUtf8Lines_(const Lines: TListPascalString; const FileName: SystemString);

implementation

uses SysUtils, Z.GBKMediaCenter, Z.NLP.Env
{$IFDEF MSWINDOWS}
  , {$IFDEF FPC}Windows{$ELSE}Winapi.Windows{$ENDIF}
{$ENDIF MSWINDOWS}
  ;

// The directory walk is defined with the loader section below but is also used
// by the older Lexicon/Corpus entry points that precede it.
procedure Collect_Files_(const Dir_: SystemString; const Opt_: TNLP_Load_Options;
  Depth_: Integer; const List_: TListPascalString; var Stat_: TNLP_Load_Stat); forward;

const
  CRLF_: array [0..1] of Byte = (13, 10);

procedure NLP_WriteUtf8Lines_(const Lines: TListPascalString; const FileName: SystemString);
var
  fs: TCore_FileStream;
  i: Integer;
  b: TBytes;
begin
  fs := TCore_FileStream.Create(FileName, fmCreate);
  try
    for i := 0 to Lines.Count - 1 do
      begin
        b := Lines[i].Bytes;
        if Length(b) > 0 then
            fs.WriteBuffer(b[0], Length(b));
        fs.WriteBuffer(CRLF_[0], 2);
      end;
  finally
    DisposeObject(fs);
  end;
end;

// Remove leading and trailing spaces, tabs and control spaces.  Done in the wide
// domain so the result never depends on the system code page.
function TrimU_(const n: TUPascalString): TUPascalString;
var
  b, e: Integer;
begin
  b := 1;
  e := n.L;
  while (b <= e) and (n[b] <= ' ') do
      inc(b);
  while (e >= b) and (n[e] <= ' ') do
      dec(e);
  if (b = 1) and (e = n.L) then
      Result := n
  else if e < b then
      Result := ''
  else
      Result := n.GetString(b, e + 1);
end;

// First whitespace separated field of a line, trimmed.
function FirstFieldU_(const n: TUPascalString): TUPascalString;
var
  i: Integer;
begin
  for i := 1 to n.L do
    if (n[i] = ' ') or (n[i] = #9) then
      begin
        Result := TrimU_(n.GetString(1, i));
        exit;
      end;
  Result := TrimU_(n);
end;

function IsCommentU_(const n: TUPascalString): Boolean;
begin
  Result := (n.L >= 1) and ((n[1] = '#') or (n[1] = ';'));
  if not Result then
      Result := (n.L >= 2) and (n[1] = '/') and (n[2] = '/');
end;

constructor TNLP_Lexicon.Create;
begin
  inherited Create;
  FWords := TNLP_WordSet.Create(NLP_HASH_WORD);
  FAdded := 0;
  FSkipped := 0;
end;

destructor TNLP_Lexicon.Destroy;
begin
  DisposeObject(FWords);
  inherited Destroy;
end;

procedure TNLP_Lexicon.Clear_;
begin
  FWords.Clear;
  FAdded := 0;
  FSkipped := 0;
end;

function TNLP_Lexicon.Add_(const Word_: TUPascalString): Boolean;
var
  p: TPascalString;
begin
  Result := False;
  p := P_From_U(TrimU_(Word_));   // wide to byte copy, bytes stay UTF-8
  if p.L = 0 then
      exit;
  if FWords.Has_(p) then
      exit;
  FWords.Include_(p);
  Result := True;
end;

function TNLP_Lexicon.Contains_(const Word_: TUPascalString): Boolean;
var
  p: TPascalString;
begin
  p := P_From_U(TrimU_(Word_));
  Result := (p.L > 0) and FWords.Has_(p);
end;

function TNLP_Lexicon.Count_: Integer;
begin
  Result := FWords.Count;
end;

function TNLP_Lexicon.ImportLine_(const Line_: TUPascalString): Boolean;
var
  w: TUPascalString;
begin
  Result := False;
  w := FirstFieldU_(Line_);
  if (w.L = 0) or IsCommentU_(w) then
      exit;
  if Add_(w) then
      Result := True;
end;

function TNLP_Lexicon.LoadFile_(const FileName: SystemString): Integer;
var
  lines: TListPascalString;
  stat: TNLP_Load_Stat;
  i: Integer;
begin
  Result := 0;
  FAdded := 0;
  FSkipped := 0;
  lines := TListPascalString.Create;
  try
    NLP_Load_Stat_Clear_(stat);
    if not NLP_Load_Text_(FileName, lines, stat) then
      begin
        // An unreadable or wrongly encoded list must not look like an empty one.
        FSkipped := 1;
        exit;
      end;
    for i := 0 to lines.Count - 1 do
      begin
        if ImportLine_(lines[i]) then
            inc(FAdded)
        else
            inc(FSkipped);
      end;
  finally
    DisposeObject(lines);
  end;
  Result := FAdded;
end;

function TNLP_Lexicon.LoadDir_(const Dir_, Mask_: SystemString): Integer;
var
  opt: TNLP_Load_Options;
  files: TListPascalString;
  stat: TNLP_Load_Stat;
  i, added, skipped: Integer;
begin
  Result := 0;
  FAdded := 0;
  FSkipped := 0;
  if not DirectoryExists(Dir_) then
      exit;
  opt := NLP_Load_Options_Default_;
  opt.Mask := Mask_;
  opt.Recursive := False;   // historical behaviour: one level only
  files := TListPascalString.Create;
  try
    NLP_Load_Stat_Clear_(stat);
    // Collect first, then load in name order, so the result is reproducible
    // (FindFirst order is whatever the file system returns).
    Collect_Files_(Dir_, opt, 0, files, stat);
    files.Sort;
    added := 0;
    skipped := 0;
    for i := 0 to files.Count - 1 do
      begin
        inc(added, LoadFile_(files[i].Text));
        inc(skipped, FSkipped);
      end;
    FAdded := added;
    FSkipped := skipped;
  finally
    DisposeObject(files);
  end;
  Result := FAdded;
end;

function TNLP_Lexicon.ToList_(const Output: TListPascalString): Integer;
begin
  if Output <> nil then
      FWords.Keys_(Output);
  Result := FWords.Count;
end;

function TNLP_Lexicon.SaveFile_(const FileName: SystemString): Boolean;
var
  lines: TListPascalString;
begin
  Result := False;
  lines := TListPascalString.Create;
  try
      FWords.Keys_(lines);
      // Sorted so the saved word list is reproducible: the hash table itself
      // has no meaningful order and a diff of two runs used to be unreadable.
      lines.Sort;
      NLP_WriteUtf8Lines_(lines, FileName);
      Result := True;
  finally
    DisposeObject(lines);
  end;
end;

function TNLP_Lexicon.MergeInto_(const Dict: THashList): Integer;
var
  names: TListPascalString;
  i: Integer;
begin
  Result := 0;
  if Dict = nil then
      exit;
  names := TListPascalString.Create;
  try
    FWords.Keys_(names);
    for i := 0 to names.Count - 1 do
      // Legacy THashList is still the keyed store of bigWordDict, so the merge
      // has to go through its SystemString API; the bytes are the same UTF-8.
      if not Dict.Exists(names[i].Text) then
        begin
          Dict.Add(names[i].Text, nil);
          inc(Result);
        end;
  finally
    DisposeObject(names);
  end;
end;

function TNLP_Lexicon.MergeIntoBigWord_: Integer;
begin
  Result := MergeInto_(bigWordDict);
end;

function TNLP_Corpus.LoadLines_(const FileName: SystemString; const Docs: TListPascalString): Integer;
var
  opt: TNLP_Load_Options;
  stat: TNLP_Load_Stat;
begin
  opt := NLP_Load_Options_Default_;
  NLP_Load_Stat_Clear_(stat);
  Result := NLP_Load_Docs_(FileName, Docs, opt, stat);
end;

function TNLP_Corpus.LoadDirEachFile_(const Dir_, Mask_: SystemString; const Docs: TListPascalString): Integer;
var
  opt: TNLP_Load_Options;
  stat: TNLP_Load_Stat;
begin
  opt := NLP_Load_Options_Default_;
  opt.Mask := Mask_;
  opt.File_Per_Doc := True;
  opt.Recursive := False;   // historical behaviour: one level only
  NLP_Load_Stat_Clear_(stat);
  Result := NLP_Load_Dir_(Dir_, Docs, opt, stat);
end;


{ TNLP_DomainMap }

constructor TNLP_DomainMap.Create;
begin
  inherited Create;
  FMap := TNLP_TextMap.Create(NLP_HASH_WORD);
  FTagCount := TNLP_CountMap.Create(NLP_HASH_TAG);
end;

destructor TNLP_DomainMap.Destroy;
begin
  DisposeObject(FMap);
  DisposeObject(FTagCount);
  inherited Destroy;
end;

procedure TNLP_DomainMap.Clear_;
begin
  FMap.Clear;
  FTagCount.Clear;
end;

function TNLP_DomainMap.Count_: Integer;
begin
  Result := FMap.Count;
end;

function TNLP_DomainMap.TagCount_: Integer;
begin
  Result := FTagCount.Count;
end;

function TNLP_DomainMap.TagOf_(const Word_: TPascalString): TPascalString;
begin
  Result := FMap.Get_(Word_);
end;

// "word<TAB>tag<TAB>freq" and "word<TAB>tag" are both accepted; only the first
// two fields matter and everything stays in the byte domain.
function TNLP_DomainMap.LoadFile_(const FileName: SystemString; const Override_: Boolean = False): Integer;
var
  Lines: TListPascalString;
  Line_, Word_, Tag_, Old_Tag_: TPascalString;
  Names: TListPascalString;
  Overrides: Integer;
  i, k, sep: Integer;
  n: Integer;
  stat: TNLP_Load_Stat;
begin
  Result := 0;
  Overrides := 0;
  Lines := TListPascalString.Create;
  try
    NLP_Load_Stat_Clear_(stat);
    if not NLP_Load_Text_(FileName, Lines, stat) then
        exit;
    for i := 0 to Lines.Count - 1 do
      begin
        Line_ := Lines[i];
        if Line_.Len = 0 then
            continue;
        sep := 0;
        k := 1;
        while k <= Line_.Len do
          begin
            if Ord(Line_[k]) = 9 then
              begin
                sep := k;
                Break;
              end;
            inc(k);
          end;
        if sep = 0 then
            continue;
        Word_ := Line_.GetString(1, sep);
        Tag_ := Line_.GetString(sep + 1, Line_.Len + 1);
        // Trim the tag only; a tag is never more than one field.
        k := 1;
        while (k <= Tag_.Len) and ((Ord(Tag_[k]) = 32) or (Ord(Tag_[k]) = 9)) do
            inc(k);
        Tag_ := Tag_.GetString(k, Tag_.Len + 1);
        k := Tag_.Len;
        while (k >= 1) and ((Ord(Tag_[k]) = 32) or (Ord(Tag_[k]) = 9)) do
            dec(k);
        Tag_ := Tag_.GetString(1, k + 1);
        if (Word_.Len = 0) or (Tag_.Len = 0) then
            continue;
        if FMap.Has_(Word_) then
          begin
            if not Override_ then
                continue;
            Old_Tag_ := FMap.Get_(Word_);
            if Old_Tag_ = Tag_ then
                continue;
            // The tag bucket of the old tag is rebuilt once after the loop,
            // because a zero counter cannot be removed from this table.
            inc(Overrides);
          end;
        FMap.Put_(Word_, Tag_);
        FTagCount.Inc_(Tag_);
        inc(Result);
      end;

    if Overrides > 0 then
      begin
        // Recompute "tag -> word count" from the finished map, so the summary
        // never lists a tag whose last word was re-tagged elsewhere.
        FTagCount.Clear;
        Names := TListPascalString.Create;
        try
          FMap.Keys_(Names);
          for i := 0 to Names.Count - 1 do
              FTagCount.Inc_(FMap.Get_(Names[i]));
        finally
          DisposeObject(Names);
        end;
      end;
  finally
    DisposeObject(Lines);
  end;
end;

procedure TNLP_DomainMap.TagSummary_(const Lines: TListPascalString);
var
  Names: TListPascalString;
  i: Integer;
  Tag_: TPascalString;
  cnt: Int64;
begin
  Names := TListPascalString.Create;
  try
    FTagCount.Keys_(Names);
    // Ascending tag order, so two runs of the same table always agree.
    Names.Sort;
    Lines.Clear;
    for i := 0 to Names.Count - 1 do
      begin
        Tag_ := Names[i];
        cnt := FTagCount.Get_(Tag_);
        Lines.Append(Tag_ + #9 + IntToStr(cnt));
      end;
  finally
    DisposeObject(Names);
  end;
end;

{ ------------------------------------------------------------------ }
{ corpus loading                                                      }
{ ------------------------------------------------------------------ }

const
  NLP_LOAD_MAX_ERRORS_ = 5;

function NLP_Load_Options_Default_: TNLP_Load_Options;
begin
  Result.Mask := '';
  Result.Recursive := True;
  Result.File_Per_Doc := False;
  Result.Max_Files := 4096;
  Result.Max_File_Bytes := Int64(64) * 1024 * 1024;
  Result.Max_Depth := 8;
  Result.Keep_Comments := False;
end;

procedure NLP_Load_Stat_Clear_(var Stat_: TNLP_Load_Stat);
begin
  Stat_.Kind := lkFile;
  Stat_.Root := '';
  Stat_.Examined := 0;
  Stat_.Loaded := 0;
  Stat_.Skipped := 0;
  Stat_.Failed := 0;
  Stat_.Lines := 0;
  Stat_.Bytes := 0;
  Stat_.Truncated := False;
  Stat_.Error := '';
end;

procedure Add_Load_Error_(var Stat_: TNLP_Load_Stat; const Msg_: SystemString);
var
  short_: SystemString;
begin
  inc(Stat_.Failed);
  if Stat_.Failed > NLP_LOAD_MAX_ERRORS_ then
      exit;
  short_ := Msg_;
  if Length(short_) > 160 then
      short_ := Copy(short_, 1, 157) + '...';
  if Stat_.Error = '' then
      Stat_.Error := short_
  else
      Stat_.Error := Stat_.Error + '; ' + short_;
end;

function Bytes_Is_Ascii_(const B: TBytes; Start_: Integer): Boolean;
var
  i: Integer;
begin
  Result := True;
  for i := Start_ to Length(B) - 1 do
    if B[i] > $7F then
        Exit(False);
end;

// A zero byte inside the first 1 KB is the practical binary marker.  UTF-16 is
// full of them, but it is recognised by its BOM before this check, and UTF-16
// without a BOM is not a format this loader accepts anyway.
function Bytes_Has_Nul_(const B: TBytes; Start_: Integer): Boolean;
var
  i, last: Integer;
begin
  last := Length(B) - 1;
  if last - Start_ >= 1024 then
      last := Start_ + 1023;
  for i := Start_ to last do
    if B[i] = 0 then
        Exit(True);
  Result := False;
end;

// Strict UTF-8: rejects overlong forms, surrogates and truncated sequences.  A
// lenient check would accept GBK bytes as UTF-8 and produce mojibake, which is
// the failure mode we are trying to rule out.
function Bytes_Is_Utf8_(const B: TBytes; Start_: Integer): Boolean;
var
  i, n: Integer;
  c, c2, c3: Byte;
begin
  Result := False;
  n := Length(B);
  i := Start_;
  while i < n do
    begin
      c := B[i];
      if c < $80 then
          inc(i)
      else if (c >= $C2) and (c <= $DF) then
        begin
          if i + 1 >= n then Exit;
          if (B[i + 1] and $C0) <> $80 then Exit;
          inc(i, 2);
        end
      else if (c >= $E0) and (c <= $EF) then
        begin
          if i + 2 >= n then Exit;
          c2 := B[i + 1];
          c3 := B[i + 2];
          if (c2 and $C0) <> $80 then Exit;
          if (c3 and $C0) <> $80 then Exit;
          if (c = $E0) and (c2 < $A0) then Exit;
          if (c = $ED) and (c2 > $9F) then Exit;
          inc(i, 3);
        end
      else if (c >= $F0) and (c <= $F4) then
        begin
          if i + 3 >= n then Exit;
          c2 := B[i + 1];
          if (c2 and $C0) <> $80 then Exit;
          if (B[i + 2] and $C0) <> $80 then Exit;
          if (B[i + 3] and $C0) <> $80 then Exit;
          if (c = $F0) and (c2 < $90) then Exit;
          if (c = $F4) and (c2 > $8F) then Exit;
          inc(i, 4);
        end
      else
          Exit;
    end;
  Result := True;
end;

// GBK: a lead byte $81..$FE followed by a trail byte in $40..$FE ($7F excluded).
function Bytes_Is_Gbk_(const B: TBytes; Start_: Integer): Boolean;
var
  i, n: Integer;
  c, c2: Byte;
begin
  Result := False;
  n := Length(B);
  i := Start_;
  while i < n do
    begin
      c := B[i];
      if c < $80 then
          inc(i)
      else if (c >= $81) and (c <= $FE) then
        begin
          if i + 1 >= n then Exit;
          c2 := B[i + 1];
          if (c2 < $40) or (c2 = $7F) or (c2 = $FF) then Exit;
          inc(i, 2);
        end
      else
          Exit;
    end;
  Result := True;
end;

function Decode_Utf8_(const B: TBytes; Start_: Integer): UnicodeString;
var
  i, n, o: Integer;
  c: Byte;
  cp: Cardinal;
begin
  Result := '';
  n := Length(B);
  if Start_ >= n then
      exit;
  SetLength(Result, n - Start_);   // always an upper bound
  i := Start_;
  o := 0;
  while i < n do
    begin
      c := B[i];
      if c < $80 then
        begin
          cp := c;
          inc(i);
        end
      else if (c and $E0) = $C0 then
        begin
          cp := (Cardinal(c and $1F) shl 6) or Cardinal(B[i + 1] and $3F);
          inc(i, 2);
        end
      else if (c and $F0) = $E0 then
        begin
          cp := (Cardinal(c and $0F) shl 12) or (Cardinal(B[i + 1] and $3F) shl 6) or
            Cardinal(B[i + 2] and $3F);
          inc(i, 3);
        end
      else
        begin
          cp := (Cardinal(c and $07) shl 18) or (Cardinal(B[i + 1] and $3F) shl 12) or
            (Cardinal(B[i + 2] and $3F) shl 6) or Cardinal(B[i + 3] and $3F);
          inc(i, 4);
        end;
      if cp > $FFFF then
        begin
          dec(cp, $10000);
          Result[o + 1] := WideChar($D800 or Word(cp shr 10));
          inc(o);
          Result[o + 1] := WideChar($DC00 or Word(cp and $3FF));
          inc(o);
        end
      else
        begin
          Result[o + 1] := WideChar(cp);
          inc(o);
        end;
    end;
  SetLength(Result, o);
end;

function Decode_Utf16_(const B: TBytes; Start_: Integer; const Little_Endian_: Boolean): UnicodeString;
var
  i, n, cnt: Integer;
  w: Word;
begin
  Result := '';
  n := Length(B);
  cnt := (n - Start_) div 2;
  if cnt <= 0 then
      exit;
  SetLength(Result, cnt);
  for i := 0 to cnt - 1 do
    begin
      if Little_Endian_ then
          w := Word(B[Start_ + i * 2]) or (Word(B[Start_ + i * 2 + 1]) shl 8)
      else
          w := Word(B[Start_ + i * 2 + 1]) or (Word(B[Start_ + i * 2]) shl 8);
      Result[i + 1] := WideChar(w);
    end;
end;

// GBK needs a code page table.  Windows has one; unix has not, and inventing a
// conversion would corrupt the text.  Empty result = "cannot decode".
function Decode_Gbk_(const B: TBytes): UnicodeString;
{$IFDEF MSWINDOWS}
var
  n, w: Integer;
{$ENDIF MSWINDOWS}
begin
  Result := '';
{$IFDEF MSWINDOWS}
  n := Length(B);
  if n = 0 then
      exit;
  w := MultiByteToWideChar(936, 0, PAnsiChar(@B[0]), n, nil, 0);
  if w <= 0 then
      exit;
  SetLength(Result, w);
  MultiByteToWideChar(936, 0, PAnsiChar(@B[0]), n, PWideChar(Result), w);
{$ENDIF MSWINDOWS}
end;

procedure Split_Text_(const Text_: TUPascalString; const Lines_: TListPascalString);
var
  i: Integer;
  cur: TUPascalString;
  ch: USystemChar;
begin
  cur := '';
  i := 1;
  while i <= Text_.L do
    begin
      ch := Text_[i];
      if (ch = #13) or (ch = #10) then
        begin
          if (ch = #13) and (i < Text_.L) and (Text_[i + 1] = #10) then
              inc(i);
          Lines_.Add(cur);
          cur := '';
        end
      else
          cur.Append(ch);
      inc(i);
    end;
  if cur.L > 0 then
      Lines_.Add(cur);
end;

function NLP_Load_Bytes_(const Data_: TBytes; const Lines_: TListPascalString;
  var Stat_: TNLP_Load_Stat; const Source_Name_: SystemString): Boolean;
var
  n, start: Integer;
  U: UnicodeString;
  Text_: TUPascalString;
  name_: SystemString;
begin
  Result := False;
  Lines_.Clear;
  n := Length(Data_);
  if n = 0 then
    begin
      // An empty file is valid input with zero lines, not an error.
      Result := True;
      exit;
    end;

  name_ := Source_Name_;
  if name_ = '' then
      name_ := '(buffer)';

  start := 0;
  if (n >= 3) and (Data_[0] = $EF) and (Data_[1] = $BB) and (Data_[2] = $BF) then
    begin
      // UTF-8 BOM: the decoder must not see it, or the first line keeps U+FEFF.
      start := 3;
      if not Bytes_Is_Utf8_(Data_, start) then
        begin
          Add_Load_Error_(Stat_, 'utf-8 bom, invalid body: ' + name_);
          exit;
        end;
      U := Decode_Utf8_(Data_, start);
    end
  else if (n >= 2) and (Data_[0] = $FF) and (Data_[1] = $FE) then
      U := Decode_Utf16_(Data_, 2, True)
  else if (n >= 2) and (Data_[0] = $FE) and (Data_[1] = $FF) then
      U := Decode_Utf16_(Data_, 2, False)
  else if Bytes_Has_Nul_(Data_, 0) then
    begin
      Add_Load_Error_(Stat_, 'binary content: ' + name_);
      exit;
    end
  else if Bytes_Is_Ascii_(Data_, 0) then
      U := Decode_Utf8_(Data_, 0)
  else if Bytes_Is_Utf8_(Data_, 0) then
      U := Decode_Utf8_(Data_, 0)
  else if Bytes_Is_Gbk_(Data_, 0) then
    begin
      U := Decode_Gbk_(Data_);
      if U = '' then
        begin
          Add_Load_Error_(Stat_, 'gbk needs a Windows code page: ' + name_);
          exit;
        end;
    end
  else
    begin
      Add_Load_Error_(Stat_, 'unknown encoding: ' + name_);
      exit;
    end;

  if U = '' then
    begin
      // A file of pure BOM bytes, or an all-newline file: nothing to hand over.
      Result := True;
      exit;
    end;

  Text_.Text := U;
  Split_Text_(Text_, Lines_);
  Result := True;
end;

function NLP_Load_Text_(const FileName_: SystemString; const Lines_: TListPascalString;
  var Stat_: TNLP_Load_Stat): Boolean;
var
  fs: TCore_FileStream;
  b: TBytes;
  sz: Int64;
begin
  Result := False;
  Lines_.Clear;
  Stat_.Kind := lkFile;
  Stat_.Root := FileName_;
  if not FileExists(FileName_) then
    begin
      Add_Load_Error_(Stat_, 'missing: ' + FileName_);
      exit;
    end;
  fs := TCore_FileStream.Create(FileName_, fmOpenRead or fmShareDenyNone);
  try
    sz := fs.Size;
    if sz > NLP_Load_Options_Default_.Max_File_Bytes then
      begin
        Add_Load_Error_(Stat_, 'too large: ' + FileName_);
        exit;
      end;
    if sz > 0 then
      begin
        SetLength(b, sz);
        fs.ReadBuffer(b[0], sz);
      end
    else
        SetLength(b, 0);
    inc(Stat_.Bytes, sz);
  finally
    DisposeObject(fs);
  end;
  Result := NLP_Load_Bytes_(b, Lines_, Stat_, FileName_);
end;

function Line_Payload_(const Line_: TUPascalString; const Keep_Comments_: Boolean;
  var Trimmed_: TUPascalString): Boolean;
var
  t: TUPascalString;
begin
  Result := False;
  t := TrimU_(Line_);
  if t.L = 0 then
      exit;
  if (not Keep_Comments_) and IsCommentU_(t) then
      exit;
  Trimmed_ := t;
  Result := True;
end;

function Docs_From_Lines_(const Lines_: TListPascalString; const Docs_: TListPascalString;
  const File_Per_Doc_, Keep_Comments_: Boolean; var Stat_: TNLP_Load_Stat): Integer;
var
  i: Integer;
  t: TUPascalString;
  doc_: TUPascalString;
begin
  Result := 0;
  if File_Per_Doc_ then
    begin
      doc_ := '';
      for i := 0 to Lines_.Count - 1 do
        begin
          if not Line_Payload_(Lines_[i], Keep_Comments_, t) then
            begin
              inc(Stat_.Skipped);
              continue;
            end;
          if doc_.L > 0 then
              doc_.Append(' ');
          doc_.Append(t);
        end;
      if doc_.L > 0 then
        begin
          if Docs_ <> nil then
              Docs_.Add(doc_);
          inc(Result);
        end;
    end
  else
    begin
      for i := 0 to Lines_.Count - 1 do
        begin
          if not Line_Payload_(Lines_[i], Keep_Comments_, t) then
            begin
              inc(Stat_.Skipped);
              continue;
            end;
          if Docs_ <> nil then
              Docs_.Add(t);
          inc(Result);
        end;
    end;
  inc(Stat_.Lines, Result);
end;

function NLP_Load_Docs_(const FileName_: SystemString; const Docs_: TListPascalString;
  const Opt_: TNLP_Load_Options; var Stat_: TNLP_Load_Stat): Integer;
var
  Lines_: TListPascalString;
  ok: Boolean;
begin
  Result := 0;
  inc(Stat_.Examined);
  Lines_ := TListPascalString.Create;
  try
    ok := NLP_Load_Text_(FileName_, Lines_, Stat_);
    if not ok then
        exit;
    inc(Stat_.Loaded);
    Result := Docs_From_Lines_(Lines_, Docs_, Opt_.File_Per_Doc, Opt_.Keep_Comments, Stat_);
  finally
    DisposeObject(Lines_);
  end;
end;

// '*', '?' and ';' separated alternatives, ASCII case folded.  A '*' that cannot
// match still backtracks, so 'a*b*c' behaves like the file system does.
function Wild_Match_At_(const Name_, Mask_: SystemString; ni, mi: Integer): Boolean;
var
  cn, cm: Char;
  star, mark: Integer;
begin
  Result := False;
  star := 0;
  mark := 0;
  while ni <= Length(Name_) do
    begin
      if (mi <= Length(Mask_)) and ((Mask_[mi] = '?') or
        (UpCase(Mask_[mi]) = UpCase(Name_[ni])) and (Mask_[mi] <> '*')) then
        begin
          inc(ni);
          inc(mi);
        end
      else if (mi <= Length(Mask_)) and (Mask_[mi] = '*') then
        begin
          star := mi;
          mark := ni;
          inc(mi);
        end
      else if star > 0 then
        begin
          inc(mark);
          ni := mark;
          mi := star + 1;
        end
      else
          exit;
    end;
  while (mi <= Length(Mask_)) and (Mask_[mi] = '*') do
      inc(mi);
  Result := mi > Length(Mask_);
end;

function Mask_Match_(const Name_, Mask_: SystemString): Boolean;
var
  i, p: Integer;
  one: SystemString;
begin
  if Mask_ = '' then
      Exit(True);
  p := 1;
  for i := 1 to Length(Mask_) + 1 do
    begin
      if (i > Length(Mask_)) or (Mask_[i] = ';') or (Mask_[i] = '|') then
        begin
          one := Copy(Mask_, p, i - p);
          one := Trim(one);
          if (one <> '') and Wild_Match_At_(Name_, one, 1, 1) then
              Exit(True);
          p := i + 1;
        end;
    end;
  Result := False;
end;

procedure Collect_Files_(const Dir_: SystemString; const Opt_: TNLP_Load_Options;
  Depth_: Integer; const List_: TListPascalString; var Stat_: TNLP_Load_Stat);
var
  sr: TSearchRec;
  rc: Integer;
  p, name_: SystemString;
begin
  if Depth_ > Opt_.Max_Depth then
    begin
      Stat_.Truncated := True;
      exit;
    end;
  // Max_Files = 0 means "no cap"; a positive value stops the walk.
  if (Opt_.Max_Files > 0) and (List_.Count >= Opt_.Max_Files) then
    begin
      Stat_.Truncated := True;
      exit;
    end;
  rc := FindFirst(IncludeTrailingPathDelimiter(Dir_) + '*', faAnyFile, sr);
  if rc <> 0 then
      exit;
  try
    repeat
      name_ := sr.Name;
      if (name_ = '') or (name_ = '.') or (name_ = '..') then
          continue;
      // Dot files are the hidden ones on unix and the ones an editor leaves
      // behind on Windows; neither is corpus material.
      if name_[1] = '.' then
          continue;
      p := IncludeTrailingPathDelimiter(Dir_) + name_;
      if (sr.Attr and faDirectory) <> 0 then
        begin
          if Opt_.Recursive then
              Collect_Files_(p, Opt_, Depth_ + 1, List_, Stat_);
        end
      else if Mask_Match_(name_, Opt_.Mask) then
        begin
          // Cap before adding: a recursive branch that has just filled the list
          // must not let the parent level append one more file afterwards.
          if (Opt_.Max_Files > 0) and (List_.Count >= Opt_.Max_Files) then
            begin
              Stat_.Truncated := True;
              Break;
            end;
          List_.Add(p);
          if (Opt_.Max_Files > 0) and (List_.Count >= Opt_.Max_Files) then
            begin
              Stat_.Truncated := True;
              Break;
            end;
        end;
    until FindNext(sr) <> 0;
  finally
    // SysUtils' overload takes the search record; Windows' one takes a handle,
    // and with both units in scope the call needs the explicit owner.
    SysUtils.FindClose(sr);
  end;
end;

function NLP_Load_Dir_(const Dir_: SystemString; const Docs_: TListPascalString;
  const Opt_: TNLP_Load_Options; var Stat_: TNLP_Load_Stat): Integer;
var
  files: TListPascalString;
  i: Integer;
begin
  Result := 0;
  Stat_.Kind := lkDir;
  Stat_.Root := Dir_;
  if not DirectoryExists(Dir_) then
    begin
      Add_Load_Error_(Stat_, 'missing dir: ' + Dir_);
      exit;
    end;
  files := TListPascalString.Create;
  try
    Collect_Files_(Dir_, Opt_, 0, files, Stat_);
    // Name order first, so the document sequence is identical on every platform.
    files.Sort;
    // Max_Files is a hard cap on what gets loaded.  The collector stops early
    // when it can, but a directory listing that was already in flight can hand
    // back one extra walk's worth of candidates, and the cap must not depend on
    // which host enumerated the directory.
    if (Opt_.Max_Files > 0) and (files.Count > Opt_.Max_Files) then
      begin
        while files.Count > Opt_.Max_Files do
            files.Delete(files.Count - 1);
        Stat_.Truncated := True;
      end;
    for i := 0 to files.Count - 1 do
        inc(Result, NLP_Load_Docs_(files[i].Text, Docs_, Opt_, Stat_));
  finally
    DisposeObject(files);
  end;
end;

function NLP_Load_From_Root_(const SubDir_: SystemString; const Docs_: TListPascalString;
  const Opt_: TNLP_Load_Options; var Stat_: TNLP_Load_Stat): Integer;
var
  root_: SystemString;
  p: SystemString;
begin
  Result := 0;
  Stat_.Kind := lkBuiltIn;
  root_ := NLP_DataRoot_.Text;
  if root_ = '' then
    begin
      Add_Load_Error_(Stat_, 'data root not ready (call NLP_Boot_ first)');
      exit;
    end;
  if (SubDir_ = '') or (SubDir_ = '.') then
      p := root_
  else
      p := umlCombineFileName(root_, SubDir_).Text;
  Stat_.Root := p;
  if DirectoryExists(p) then
      Result := NLP_Load_Dir_(p, Docs_, Opt_, Stat_)
  else if FileExists(p) then
      Result := NLP_Load_Docs_(p, Docs_, Opt_, Stat_)
  else
      Add_Load_Error_(Stat_, 'missing in data root: ' + SubDir_);
  Stat_.Kind := lkBuiltIn;
end;

function NLP_Load_Source_(Kind_: TNLP_Load_Kind; const Arg_: SystemString;
  const Docs_: TListPascalString; const Opt_: TNLP_Load_Options;
  var Stat_: TNLP_Load_Stat): Integer;
begin
  case Kind_ of
    lkFile: Result := NLP_Load_Docs_(Arg_, Docs_, Opt_, Stat_);
    lkDir: Result := NLP_Load_Dir_(Arg_, Docs_, Opt_, Stat_);
    lkBuiltIn: Result := NLP_Load_From_Root_(Arg_, Docs_, Opt_, Stat_);
  else
      Result := 0;
  end;
end;

function NLP_Mask_Match_(const Name_, Mask_: SystemString): Boolean;
begin
  Result := Mask_Match_(Name_, Mask_);
end;

function NLP_Load_Stat_Text_(const Stat_: TNLP_Load_Stat): SystemString;
var
  kind_: SystemString;
  kb: Int64;
begin
  case Stat_.Kind of
    lkFile: kind_ := 'file';
    lkDir: kind_ := 'dir';
    lkBuiltIn: kind_ := 'built-in';
  else
      kind_ := '?';
  end;
  kb := Stat_.Bytes div 1024;
  Result := Format('%s %d files %d lines fail %d skip %d %d KB', [
    kind_, Stat_.Loaded, Stat_.Lines, Stat_.Failed, Stat_.Skipped, kb]);
  if Stat_.Truncated then
      Result := Result + ' truncated';
  if Stat_.Error <> '' then
      Result := Result + ' | ' + Stat_.Error;
end;

end.
