{
  Z.NLP.Env - where the NLP data lives, resolved once and shared by everybody.

  Why this unit exists
  --------------------
  Every program in this family needs the same five tables (stop words, word
  frequencies, domain tags, IDF, sentiment weights) and the same corpora.  Until
  now each program carried its own literal such as '..\data\lexicon\freq_all.txt',
  which silently encoded how deep the program sat in the tree: a test in
  nlp_test\tests needed '..\..\nlp_data', a tool in nlp_tools needed
  '..\nlp_data', and the demo needed a third spelling.  Moving one program one
  level broke it, and a wrong depth fails as "0 words loaded" rather than as an
  error.

  So the depth question is answered in exactly one place.  A caller writes

    NLP_DataPath_('lexicon\freq_all.txt')

  and gets an absolute path to the table, wherever the caller happens to live.

  Resolution order (first hit wins, no guessing beyond these steps):
    1. NLP_SetDataRoot_ was called explicitly (tests and unusual deployments).
    2. environment variable NLP_DATA points at an existing directory.
    3. the current directory itself is the data root (it contains lexicon\).
    4. the current directory, then each parent up to NLP_DataSearchLevels, is
       tested for a child directory nlp_data\ : the standard layout, where the
       library root holds nlp_data\lexicon and nlp_data\corpus next to the
       Z.NLP.* units.
    5. the same climb starting at the directory the executable lives in, so a
       binary shipped inside the tree still finds its data when the caller
       launched it from an unrelated working directory.
    6. otherwise <cwd>\nlp_data is returned unresolved, so the failure message
       names a real candidate instead of an empty string.

  The result is cached: resolution touches the file system, and a per-call stat
  of six directories for every table would show up in the load timings.
}

unit Z.NLP.Env;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}

interface

uses SysUtils, Z.Core, Z.PascalStrings, Z.UPascalStrings;

const
  // How many parent directories the search may climb.  The deepest standard
  // layout is nlp_test\tests (two levels below the library root), so five leaves
  // room for a wrapper directory without turning the search into a file system
  // crawl.
  NLP_DataSearchLevels = 5;

// Absolute directory that holds lexicon\ and corpus\.  Resolved on first use.
function NLP_DataRoot_: TPascalString;

// Point the resolver at an explicit directory.  An empty string restores the
// automatic search.  Call this before the first NLP_DataRoot_ call when a test
// wants to prove behaviour against a private data set.
procedure NLP_SetDataRoot_(const Dir_: SystemString);

// Absolute path of a file relative to the data root, e.g. 'lexicon\idf_all.txt'.
// The relative part is appended verbatim, so the caller keeps control of the
// sub directory layout.
function NLP_DataPath_(const Rel_: SystemString): SystemString;

// True when the relative path exists below the resolved data root.  Loaders that
// can degrade gracefully (missing IDF table, missing sentiment table) use this
// instead of failing on an unreadable file.
function NLP_DataFileExists_(const Rel_: SystemString): Boolean;

// Human readable description of how the root was resolved ('override',
// 'env:NLP_DATA', 'search:<dir>', 'exe:<dir>', 'cwd', 'fallback'), for the
// start-up banner of the demo and for error messages.
function NLP_DataRootSource_: TPascalString;

// Library root: the directory that holds nlp_data\ together with Dict\,
// ObjectData\, Learn\ and the Z.NLP.* units themselves.  It is derived as the
// parent of the data root, so an explicit override still yields the directory
// that override lives in.
function NLP_RootDir_: SystemString;

// Path of a file below the library root, e.g. 'Dict\BIG-TEXT'.  This is for
// inputs that are not part of the data set (the shipped dictionaries) but that
// nevertheless must be found without hard coding a directory depth.
function NLP_RootPath_(const Rel_: SystemString): SystemString;

// Directory for generated artefacts: nlp_test\build\scratch next to the data
// root.  Keeping the write side out of the library root matters because a demo
// that saves a model file next to the sources pollutes a shared directory, and
// copies of the tree then disagree about what is source and what is output.
function NLP_ScratchDir_: SystemString;
// Path below the scratch directory.  The parent directory is created on demand,
// which is the one place this unit is allowed to write: a caller asking for a
// scratch path has already decided to produce an artefact there.
function NLP_ScratchPath_(const Rel_: SystemString): SystemString;

implementation

var
  // TPascalString is a managed record, not a string: an "= ''" initialiser is
  // a syntax error, and a zeroed record already is the empty value.
  G_Root: TPascalString;        // cached resolved root
  G_Source: TPascalString;      // how G_Root was obtained
  G_Override: TPascalString;    // explicit value from NLP_SetDataRoot_
  G_Resolved: Boolean = False;  // False until the first successful resolve

// A directory qualifies as a library root when it has nlp_data\lexicon\, not
// merely nlp_data\: an empty skeleton directory must not win the search over the
// real one.
// The data tree is composed of backslash literals throughout the library, and
// they are part of the documented layout ('lexicon\idf_all.txt').  Joining with
// string concatenation therefore only works on Windows: on Linux/FreeBSD a
// backslash is an ordinary character in a file name, so 'lexicon\x.txt' never
// resolves and every table silently loads as zero.  Normalise the relative part
// once, here, and keep PathDelim in the joins.
function NLP_Rel_(const Rel_: SystemString): SystemString;
begin
  Result := Rel_;
{$IFDEF UNIX}
  Result := StringReplace(Result, '\', PathDelim, [rfReplaceAll]);
{$ENDIF}
end;

function IsLibraryRoot_(const Dir_: SystemString): Boolean;
begin
  Result := DirectoryExists(Dir_ + PathDelim + NLP_Rel_('nlp_data\lexicon'));
end;

// The data root itself contains lexicon\ and corpus\ side by side.
function IsDataRoot_(const Dir_: SystemString): Boolean;
begin
  Result := DirectoryExists(Dir_ + PathDelim + 'lexicon');
end;

// A directory that *contains* nlp_data rather than being it.  The demo tree is
// laid out this way: the binaries live in <tree>\Binary and the data in
// <tree>\Binary\nlp_data, so the folder that holds the executable is a host, not
// a data root.  Without this test the resolver only found the data when the
// process happened to start inside Binary, and a double-click from anywhere else
// fell through to the fallback path.
function IsDataHost_(const Dir_: SystemString): Boolean;
begin
  Result := DirectoryExists(Dir_ + PathDelim + NLP_Rel_('nlp_data\lexicon'));
end;

// Climb from StartDir towards the file system root looking for the layout that
// holds nlp_data\lexicon.  Returns '' when no ancestor qualifies.
function SearchUp_(const StartDir: SystemString): SystemString;
var
  dir, parent: SystemString;
  level: Integer;
begin
  Result := '';
  dir := StartDir;
  for level := 0 to NLP_DataSearchLevels do
    begin
      if IsLibraryRoot_(dir) then
        begin
          Result := dir;
          Exit;
        end;
      parent := ExtractFileDir(dir);
      // ExtractFileDir('C:\') returns 'C:\' again: stop instead of looping.
      if (parent = '') or (parent = dir) then
          Break;
      dir := parent;
    end;
end;

procedure Resolve_;
var
  cwd, exeDir, hit: SystemString;
  env_: SystemString;
begin
  if G_Resolved then
      Exit;

  // 1. explicit override.  An override that does not exist is reported as
  //    'override-missing' instead of being silently replaced by a search hit:
  //    a caller that named a directory deserves to hear that it is wrong, and
  //    the fallback would otherwise mask a typo in a deployment script.
  if G_Override <> '' then
    begin
      G_Root := G_Override;
      // DirectoryExists has a string and a UnicodeString overload; passing the
      // record itself makes FPC report an ambiguous call, so hand it the text.
      if DirectoryExists(G_Root.Text) then
        begin
          G_Source := 'override';
          G_Resolved := True;
        end
      else
        begin
          G_Source := 'override-missing';
          G_Resolved := False;
        end;
      Exit;
    end;

  // 2. environment variable, useful for a deployed copy that keeps data on
  //    another volume.  Only an existing directory is accepted.
  env_ := GetEnvironmentVariable('NLP_DATA');
  if (env_ <> '') and DirectoryExists(env_) then
    begin
      G_Root := env_;
      G_Source := 'env:NLP_DATA';
      G_Resolved := True;
      Exit;
    end;

  cwd := GetCurrentDir;

  // 3b. the working directory may be the host of nlp_data (the Binary folder
  //     that ships beside the data) rather than the data root itself.
  if IsDataHost_(cwd) then
    begin
      G_Root := cwd + PathDelim + 'nlp_data';
      G_Source := 'cwd-host';
      G_Resolved := True;
      Exit;
    end;

  // 4. the current directory is already the data root; checked before the
  //    upward search because it is the cheapest case and unambiguous.
  if IsDataRoot_(cwd) then
    begin
      G_Root := cwd;
      G_Source := 'cwd';
      G_Resolved := True;
      Exit;
    end;

  // 4. climb from the working directory towards the library root
  hit := SearchUp_(cwd);
  if hit <> '' then
    begin
      G_Root := hit + PathDelim + 'nlp_data';
      G_Source := 'search:' + hit;
      G_Resolved := True;
      Exit;
    end;

  // 5. the same climb from the executable's own directory: the binary sits
  //    inside the tree, so this answers "copy the tree anywhere, run it from
  //    anywhere".  Kept after the cwd search so an explicit working directory
  //    still wins when it names a different copy of the tree.
  exeDir := ExtractFileDir(ParamStr(0));
  // 5b. the executable's own folder may host nlp_data: this is the deployed
  //     layout (Binary\*.exe beside Binary\nlp_data), and it is the answer for
  //     "copy the tree anywhere, run it from anywhere".
  if (exeDir <> '') and IsDataHost_(exeDir) then
    begin
      G_Root := exeDir + PathDelim + 'nlp_data';
      G_Source := 'exe-host';
      G_Resolved := True;
      Exit;
    end;
  if (exeDir <> '') and (exeDir <> cwd) then
    begin
      hit := SearchUp_(exeDir);
      if hit <> '' then
        begin
          G_Root := hit + PathDelim + 'nlp_data';
          G_Source := 'exe:' + hit;
          G_Resolved := True;
          Exit;
        end;
    end;

  // 6. unresolved, but named: the caller's error message stays actionable.
  G_Root := cwd + PathDelim + 'nlp_data';
  G_Source := 'fallback';
  G_Resolved := False;
end;

function NLP_DataRoot_: TPascalString;
begin
  Resolve_;
  Result := G_Root;
end;

procedure NLP_SetDataRoot_(const Dir_: SystemString);
begin
  G_Override := Dir_;
  G_Root := '';
  G_Source := '';
  G_Resolved := False;
end;

function NLP_DataPath_(const Rel_: SystemString): SystemString;
begin
  Result := NLP_DataRoot_ + PathDelim + NLP_Rel_(Rel_);
end;

function NLP_DataFileExists_(const Rel_: SystemString): Boolean;
begin
  Result := FileExists(NLP_DataPath_(Rel_));
end;

function NLP_DataRootSource_: TPascalString;
begin
  Resolve_;
  Result := G_Source;
end;

function NLP_RootDir_: SystemString;
begin
  // The data root is <library root>\nlp_data by construction, so its parent is
  // the library root.  ExtractFileDir on the record would hit the ambiguous
  // overload for the same reason DirectoryExists does, hence .Text.
  Result := ExtractFileDir(NLP_DataRoot_.Text);
end;

function NLP_RootPath_(const Rel_: SystemString): SystemString;
begin
  Result := NLP_RootDir_ + PathDelim + NLP_Rel_(Rel_);
end;

function NLP_ScratchDir_: SystemString;
var
  rel: SystemString;
begin
  // When the root was overridden to a private data set the scratch directory
  // still lands beside that override, which keeps a test run from writing into
  // the shared tree.
  rel := NLP_Rel_('nlp_test\build\scratch');
  Result := NLP_RootDir_ + PathDelim + rel;
end;

function NLP_ScratchPath_(const Rel_: SystemString): SystemString;
var
  dir: SystemString;
begin
  Result := NLP_ScratchDir_ + PathDelim + NLP_Rel_(Rel_);
  dir := ExtractFileDir(Result);
  if (dir <> '') and (not DirectoryExists(dir)) then
      ForceDirectories(dir);
end;

end.
