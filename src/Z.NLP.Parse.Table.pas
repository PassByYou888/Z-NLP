(* ******************************************************************************
  * Z.NLP.Parse.Table - turn pasted tabular text into rows and cells
  *
  * The case that motivates this unit: a clerk forwards a mail with a table
  * pasted in it, a log is a wall of pipe separated lines, or an exported file
  * is comma separated with quotes inside the values.  All three are tables, and
  * a batch job needs the same two columns out of each of them.
  *
  *   T := TNLP_Table.Create_;
  *   if NLP_Parse_Table_(Text, T) then
  *     for i := 1 to T.Row_Count - 1 do
  *       Sum := Sum + Str_To_Double(T.Cell_(i, T.Col_Index_('金额')));
  *
  * ===========================================================================
  * What is recognised, and in which order
  * ===========================================================================
  *   1. markdown   | a | b |  followed by a |---|:--:| separator line
  *   2. comma CSV  with quotes, doubled quotes, and newlines inside a cell
  *   3. tab TSV    the same parser, tab as the delimiter
  *   4. aligned    columns separated by two or more spaces, no delimiters
  *   5. key: value one pair per line, 名称：值 or 名称<tab>值
  *
  *   Detection is ordered because the shapes overlap: a pipe table is also a
  *   line of text, and a key:value block also has two "columns" if you look at
  *   it sideways.  The first shape whose structure actually holds wins, and a
  *   caller that knows the shape calls the specific parser instead of guessing.
  *
  * ===========================================================================
  * Header, and what is not claimed
  * ===========================================================================
  *   A markdown separator line proves the row above is a header.  For CSV the
  *   guess is deliberately weak - first row without digits, later rows with
  *   them - because a header is a convention of the producer, not of the file,
  *   and Header_ is writable so the caller can correct the guess.
  *
  *   This unit does not decide what a cell means.  Str_To_Double on a cell, or
  *   a schema over a joined row, is the next step, and keeping the two apart is
  *   what lets "parse the table" and "read the fields" be tested separately.
  ****************************************************************************** *)
unit Z.NLP.Parse.Table;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}

interface

uses SysUtils, Z.Core, Z.PascalStrings, Z.UPascalStrings, Z.ListEngine,
  Z.NLP.Parse.Core;

type
  TNLP_TableKind = (tkNone, tkMarkdown, tkCSV, tkTSV, tkAligned, tkKeyValue);

  TNLP_Str_Row = array of USystemString;
  TNLP_Str_Rows = array of TNLP_Str_Row;

  TNLP_Table = class
  private
    FKind: TNLP_TableKind;
    FRows: TNLP_Str_Rows;
    FHeader: Boolean;
    function Get_Row_Count: Integer;
    function Get_Col_Count: Integer;
  public
    constructor Create_;
    procedure Clear_;

    property Kind: TNLP_TableKind read FKind write FKind;
    // True when row 0 is a header row; writable, because only the producer
    // really knows.
    property Header_: Boolean read FHeader write FHeader;
    property Row_Count: Integer read Get_Row_Count;
    // The widest row; short rows read as '' rather than failing.
    property Col_Count: Integer read Get_Col_Count;

    // Append a row.  Kept public so a caller can build a table to write out.
    procedure Add_Row_(const Cells: array of USystemString);

    function Cell_(const Row_, Col_: Integer): USystemString;
    function Row_Cells_(const Row_: Integer): TNLP_Str_Row;
    // -1 when the name is not a header cell.
    function Col_Index_(const Name_: USystemString): Integer;
    // Cell of a named column; '' when either the row or the name is missing.
    function Cell_By_(const Row_: Integer; const Col_Name: USystemString): USystemString;

    function To_Text_: USystemString;
    function To_CSV_: USystemString;
  end;

// 'markdown', 'csv', ... for a log line or a test name.
function NLP_Table_Kind_Name_(const Kind: TNLP_TableKind): USystemString;

// Auto detect, in the order documented above.  T is cleared either way.
function NLP_Parse_Table_(const Text_: USystemString; out T: TNLP_Table): Boolean;
{ A pasted document is usually a header block, a blank line, then the table.
  The whole text detectors see the header lines first and call the lot a
  key-value block, so the table is searched block by block and the richest
  tabular block wins.  Block_Index is 0 based; -1 means the whole text was
  used because no block on its own was tabular.  This is the segmentation step
  the document structure mode needs, and it never returns a key-value block
  when a real grid exists somewhere in the text. }
function NLP_Parse_Table_Best_(const Text_: USystemString; out T: TNLP_Table;
  out Block_Index: Integer): Boolean;
function NLP_Parse_Markdown_Table_(const Text_: USystemString;
  out T: TNLP_Table): Boolean;
// Delim := ',' or #9; anything else is allowed too.
function NLP_Parse_CSV_Table_(const Text_: USystemString;
  const Delim: USystemChar; out T: TNLP_Table): Boolean;
function NLP_Parse_Aligned_Table_(const Text_: USystemString;
  out T: TNLP_Table): Boolean;
function NLP_Parse_KeyValue_Table_(const Text_: USystemString;
  out T: TNLP_Table): Boolean;

implementation

{ -------------------------------------------------------------------------- }
{ text splitting                                                             }
{ -------------------------------------------------------------------------- }

// Lines without their line ends.  A trailing empty line is not a row.
// CRLF, LF and a lone CR all end a line: text that came through an old mail
// gateway or a clipboard conversion has CR only, and one long line is a table
// the caller then cannot use.
function Split_Lines_(const Text_: USystemString): TNLP_Str_Row;
var
  i, n, st: Integer;
begin
  SetLength(Result, 0);
  n := 0;
  st := 1;
  i := 1;
  while i <= Length(Text_) do
    begin
      if (Text_[i] = #10) or (Text_[i] = #13) then
        begin
          SetLength(Result, n + 1);
          Result[n] := NLP_Slice_(Text_, st, i - st);
          Inc(n);
          if (Text_[i] = #13) and (i < Length(Text_)) and (Text_[i + 1] = #10) then
              Inc(i);
          st := i + 1;
        end;
      Inc(i);
    end;
  if st <= Length(Text_) then
    begin
      SetLength(Result, n + 1);
      Result[n] := NLP_Slice_(Text_, st, Length(Text_) - st + 1);
      Inc(n);
    end;
  // Drop trailing blank lines: a file that ends with a newline is not a table
  // with an empty last row.
  while (n > 0) and (NLP_Trim_(Result[n - 1]) = '') do
    begin
      Dec(n);
      SetLength(Result, n);
    end;
end;

// A line of a pipe table, split on unescaped pipes, outer pipes removed.
// \| inside a cell becomes a literal pipe: a markdown cell that shows 'a|b'
// has to be written 'a\|b', and the backslash is not part of the value.
function Split_Pipes_(const Line: USystemString): TNLP_Str_Row;
var
  i, n: Integer;
  s, cur: USystemString;
begin
  SetLength(Result, 0);
  s := NLP_Trim_(Line);
  if (Length(s) > 0) and (s[1] = '|') then
      s := Copy(s, 2, Length(s) - 1);
  if (Length(s) > 0) and (s[Length(s)] = '|') then
      s := Copy(s, 1, Length(s) - 1);
  n := 0;
  cur := '';
  i := 1;
  while i <= Length(s) do
    begin
      if (s[i] = '\') and (i < Length(s)) and ((s[i + 1] = '|') or (s[i + 1] = '\')) then
        begin
          cur := cur + s[i + 1];
          Inc(i, 2);
        end
      else if s[i] = '|' then
        begin
          SetLength(Result, n + 1);
          Result[n] := NLP_Trim_(cur);
          Inc(n);
          cur := '';
          Inc(i);
        end
      else
        begin
          cur := cur + s[i];
          Inc(i);
        end;
    end;
  SetLength(Result, n + 1);
  Result[n] := NLP_Trim_(cur);
end;

// One cell of an aligned table: a run of two or more spaces starts a new cell.
function Split_Run_(const Line: USystemString): TNLP_Str_Row;
var
  i, n, st: Integer;
  sp: Integer;
begin
  SetLength(Result, 0);
  n := 0;
  st := 1;
  i := 1;
  while i <= Length(Line) do
    begin
      if (Line[i] = #9) or (Line[i] = ' ') then
        begin
          sp := 0;
          while (i + sp <= Length(Line)) and ((Line[i + sp] = ' ') or
            (Line[i + sp] = #9)) do
              Inc(sp);
          if (sp >= 2) or (Line[i] = #9) then
            begin
              SetLength(Result, n + 1);
              Result[n] := NLP_Trim_(Copy(Line, st, i - st));
              Inc(n);
              st := i + sp;
            end
          else
              Inc(st, sp);
          Inc(i, sp);
        end
      else
          Inc(i);
    end;
  SetLength(Result, n + 1);
  Result[n] := NLP_Trim_(Copy(Line, st, Length(Line) - st + 1));
end;

function Trim_Cells_(const Cells: TNLP_Str_Row): TNLP_Str_Row;
var
  i: Integer;
begin
  SetLength(Result, Length(Cells));
  for i := 0 to High(Cells) do
      Result[i] := NLP_Trim_(Cells[i]);
end;

function Non_Empty_Count_(const Cells: TNLP_Str_Row): Integer;
var
  i: Integer;
begin
  Result := 0;
  for i := 0 to High(Cells) do
    if Cells[i] <> '' then
        Inc(Result);
end;

// Delimiters outside quoted regions - what a CSV looks like before parsing.
function Count_Delim_(const Line: USystemString; const Delim: USystemChar): Integer;
var
  i: Integer;
  inq: Boolean;
begin
  Result := 0;
  inq := False;
  i := 1;
  while i <= Length(Line) do
    begin
      if Line[i] = '"' then
        begin
          if inq and (i < Length(Line)) and (Line[i + 1] = '"') then
              Inc(i)
          else
              inq := not inq;
        end
      else if (not inq) and (Line[i] = Delim) then
          Inc(Result);
      Inc(i);
    end;
end;

{ -------------------------------------------------------------------------- }
{ TNLP_Table                                                                 }
{ -------------------------------------------------------------------------- }

constructor TNLP_Table.Create_;
begin
  inherited Create;
  SetLength(FRows, 0);
  FKind := tkNone;
  FHeader := False;
end;

procedure TNLP_Table.Clear_;
begin
  SetLength(FRows, 0);
  FKind := tkNone;
  FHeader := False;
end;

function TNLP_Table.Get_Row_Count: Integer;
begin
  Result := Length(FRows);
end;

function TNLP_Table.Get_Col_Count: Integer;
var
  i: Integer;
begin
  Result := 0;
  for i := 0 to High(FRows) do
    if Length(FRows[i]) > Result then
        Result := Length(FRows[i]);
end;

procedure TNLP_Table.Add_Row_(const Cells: array of USystemString);
var
  n, i: Integer;
begin
  n := Length(FRows);
  SetLength(FRows, n + 1);
  SetLength(FRows[n], Length(Cells));
  for i := 0 to High(Cells) do
      FRows[n][i] := Cells[i];
end;

function TNLP_Table.Cell_(const Row_, Col_: Integer): USystemString;
begin
  if (Row_ < 0) or (Row_ > High(FRows)) then
      Exit('');
  if (Col_ < 0) or (Col_ > High(FRows[Row_])) then
      Exit('');
  Result := FRows[Row_][Col_];
end;

function TNLP_Table.Row_Cells_(const Row_: Integer): TNLP_Str_Row;
var
  i: Integer;
begin
  SetLength(Result, 0);
  if (Row_ < 0) or (Row_ > High(FRows)) then
      Exit;
  SetLength(Result, Length(FRows[Row_]));
  for i := 0 to High(FRows[Row_]) do
      Result[i] := FRows[Row_][i];
end;

function TNLP_Table.Col_Index_(const Name_: USystemString): Integer;
var
  i: Integer;
begin
  Result := -1;
  if Length(FRows) = 0 then
      Exit;
  for i := 0 to High(FRows[0]) do
    if NLP_Trim_(FRows[0][i]) = Name_ then
        Exit(i);
end;

function TNLP_Table.Cell_By_(const Row_: Integer;
  const Col_Name: USystemString): USystemString;
begin
  Result := Cell_(Row_, Col_Index_(Col_Name));
end;

function TNLP_Table.To_Text_: USystemString;
var
  r, c: Integer;
begin
  Result := '';
  for r := 0 to High(FRows) do
    begin
      for c := 0 to High(FRows[r]) do
        begin
          if c > 0 then
              Result := Result + #9;
          Result := Result + FRows[r][c];
        end;
      Result := Result + #13#10;
    end;
end;

function TNLP_Table.To_CSV_: USystemString;
var
  r, c: Integer;
begin
  Result := '';
  for r := 0 to High(FRows) do
    begin
      for c := 0 to High(FRows[r]) do
        begin
          if c > 0 then
              Result := Result + ',';
          Result := Result + NLP_CSV_Cell_(FRows[r][c]);
        end;
      Result := Result + #13#10;
    end;
end;

{ -------------------------------------------------------------------------- }
{ detection                                                                  }
{ -------------------------------------------------------------------------- }

function NLP_Table_Kind_Name_(const Kind: TNLP_TableKind): USystemString;
begin
  case Kind of
    tkMarkdown: Result := 'markdown';
    tkCSV: Result := 'csv';
    tkTSV: Result := 'tsv';
    tkAligned: Result := 'aligned';
    tkKeyValue: Result := 'keyvalue';
  else
    Result := 'none';
  end;
end;

// A markdown separator cell: dashes, optionally with colons for alignment.
function Is_Sep_Cell_(const S: USystemString): Boolean;
var
  i, dash: Integer;
begin
  Result := False;
  dash := 0;
  if S = '' then
      Exit;
  for i := 1 to Length(S) do
    begin
      if S[i] = '-' then
          Inc(dash)
      else if S[i] <> ':' then
          Exit;
    end;
  Result := dash > 0;
end;

function NLP_Parse_Markdown_Table_(const Text_: USystemString;
  out T: TNLP_Table): Boolean;
var
  Lines: TNLP_Str_Row;
  i, k, sep: Integer;
  Cells: TNLP_Str_Row;
  All_Sep: Boolean;
begin
  Result := False;
  T.Clear_;
  Lines := Split_Lines_(Text_);
  if Length(Lines) < 2 then
      Exit;
  sep := -1;
  for i := 0 to High(Lines) - 1 do
    if Pos('|', Lines[i]) > 0 then
      begin
        Cells := Split_Pipes_(Lines[i + 1]);
        All_Sep := Length(Cells) > 0;
        for k := 0 to High(Cells) do
          if not Is_Sep_Cell_(Cells[k]) then
              All_Sep := False;
        // The separator must have as many cells as the header: a single '---'
        // line under a pipe row is a rule in a document, not a table.
        if All_Sep and (Length(Cells) = Length(Split_Pipes_(Lines[i]))) then
          begin
            sep := i;
            Break;
          end;
      end;
  if sep < 0 then
      Exit;

  // A header of one cell is a bullet with a rule under it, not a table.
  Cells := Split_Pipes_(Lines[sep]);
  if (Length(Cells) < 2) or (Non_Empty_Count_(Cells) < 2) then
      Exit;

  T.Kind := tkMarkdown;
  T.Header_ := True;
  T.Add_Row_(Trim_Cells_(Cells));
  for i := sep + 2 to High(Lines) do
    begin
      if NLP_Trim_(Lines[i]) = '' then
          Continue;
      if Pos('|', Lines[i]) = 0 then
          Continue;
      T.Add_Row_(Trim_Cells_(Split_Pipes_(Lines[i])));
    end;
  Result := T.Row_Count >= 1;
end;

// The full CSV parser: quotes, doubled quotes, and a newline inside a cell.
function NLP_Parse_CSV_Table_(const Text_: USystemString;
  const Delim: USystemChar; out T: TNLP_Table): Boolean;
var
  i, L: Integer;
  cur: USystemString;
  Cells: TNLP_Str_Row;
  InQ: Boolean;
  c: USystemChar;

  procedure Push_Cell_;
  begin
    SetLength(Cells, Length(Cells) + 1);
    Cells[High(Cells)] := cur;
    cur := '';
  end;

  // A blank line is skipped, not turned into a one cell row: exported files are
  // full of them and an empty row in the middle of data reads as a blank record.
  procedure Push_Row_;
  begin
    if (Length(Cells) = 0) and (cur = '') then
        Exit;
    Push_Cell_;
    T.Add_Row_(Cells);
    SetLength(Cells, 0);
  end;

begin
  Result := False;
  T.Clear_;
  L := Length(Text_);
  SetLength(Cells, 0);
  cur := '';
  InQ := False;
  i := 1;
  while i <= L do
    begin
      c := Text_[i];
      if InQ then
        begin
          if c = '"' then
            begin
              if (i < L) and (Text_[i + 1] = '"') then
                begin
                  cur := cur + '"';
                  Inc(i);
                end
              else
                  InQ := False;
            end
          else
              cur := cur + c;
        end
      else if (c = '"') and (cur = '') then
          InQ := True
      else if c = Delim then
          Push_Cell_
      else if c = #13 then
        begin
          // CRLF ends one row; a lone CR ends a row too.
          if (i < L) and (Text_[i + 1] = #10) then
              Inc(i);
          Push_Row_;
        end
      else if c = #10 then
          Push_Row_
      else
          cur := cur + c;
      Inc(i);
    end;
  // A file whose last line has no line end still ends with a row.
  if (cur <> '') or (Length(Cells) > 0) then
      Push_Row_;
  if T.Row_Count > 0 then
    begin
      if Delim = #9 then
          T.Kind := tkTSV
      else
          T.Kind := tkCSV;
    end;
  Result := T.Row_Count > 0;
end;

function Row_Has_Digit_(const Cells: TNLP_Str_Row): Boolean;
var
  i, k: Integer;
begin
  Result := False;
  for i := 0 to High(Cells) do
    for k := 1 to Length(Cells[i]) do
      if NLP_Is_Digit_(Cells[i][k]) then
          Exit(True);
end;

function Row_Has_Text_(const Cells: TNLP_Str_Row): Boolean;
var
  i: Integer;
begin
  Result := False;
  for i := 0 to High(Cells) do
    if Cells[i] <> '' then
        Exit(True);
end;

// The header guess: a row of labels above rows of values.  It is only a guess,
// so it stays conservative - no digits above, digits below.
function Guess_Header_(const T: TNLP_Table): Boolean;
var
  r: Integer;
  First, Later: Boolean;
begin
  Result := False;
  if T.Row_Count < 2 then
      Exit;
  First := not Row_Has_Digit_(T.Row_Cells_(0));
  if not First then
      Exit;
  Later := False;
  for r := 1 to T.Row_Count - 1 do
    if Row_Has_Digit_(T.Row_Cells_(r)) then
        Later := True;
  Result := Later and Row_Has_Text_(T.Row_Cells_(0));
end;

function NLP_Parse_Aligned_Table_(const Text_: USystemString;
  out T: TNLP_Table): Boolean;
var
  Lines: TNLP_Str_Row;
  Cells: TNLP_Str_Row;
  i, cols, good: Integer;
begin
  Result := False;
  T.Clear_;
  Lines := Split_Lines_(Text_);
  if Length(Lines) < 2 then
      Exit;
  cols := 0;
  good := 0;
  for i := 0 to High(Lines) do
    begin
      if NLP_Trim_(Lines[i]) = '' then
          Continue;
      Cells := Split_Run_(Lines[i]);
      if Length(Cells) < 2 then
          Continue;
      if cols = 0 then
          cols := Length(Cells);
      if Length(Cells) = cols then
          Inc(good);
    end;
  // Two aligned rows at least: one row with two spaces in it is a sentence.
  if (cols < 2) or (good < 2) then
      Exit;
  T.Kind := tkAligned;
  for i := 0 to High(Lines) do
    begin
      if NLP_Trim_(Lines[i]) = '' then
          Continue;
      Cells := Split_Run_(Lines[i]);
      if Length(Cells) < 2 then
          Continue;
      T.Add_Row_(Cells);
    end;
  T.Header_ := Guess_Header_(T);
  Result := T.Row_Count >= 2;
end;

// 名称：值, 名称=值, 名称<tab>值 - the shape of a form pasted into a mail.
function Split_KeyValue_(const Line: USystemString;
  out K, V: USystemString): Boolean;
var
  i, at: Integer;
  c: USystemChar;
begin
  Result := False;
  K := '';
  V := '';
  at := 0;
  for i := 1 to Length(Line) do
    begin
      c := Line[i];
      // The colon in "https://" belongs to a URL scheme, not to a label.
      if (c = ':') and (i + 2 <= Length(Line)) and (Line[i + 1] = '/') and
         (Line[i + 2] = '/') then
          Continue;
      if (c = ':') or (c = '：') or (c = '=') or (c = #9) then
        begin
          at := i;
          Break;
        end;
    end;
  if at < 2 then
      Exit;
  K := NLP_Trim_(Copy(Line, 1, at - 1));
  V := NLP_Trim_(Copy(Line, at + 1, Length(Line) - at));
  if (K = '') or (V = '') then
      Exit;
  // A key is a label, not prose: short, and without sentence punctuation.
  if (Length(K) > 24) or (Pos('。', K) > 0) or (Pos('，', K) > 0) or
    (Pos(',', K) > 0) then
      Exit;
  // A value that ends a sentence is prose that happens to have a colon in it,
  // and "请注意：本单需在三天内确认，逾期作废。" is not a field.
  if Pos('。', V) > 0 then
      Exit;
  // 15:30 is a time, not a key and a value.
  if (Length(K) <= 2) and (NLP_Digit_Value_(K[1]) >= 0) then
      Exit;
  Result := True;
end;

function NLP_Parse_KeyValue_Table_(const Text_: USystemString;
  out T: TNLP_Table): Boolean;
var
  Lines: TNLP_Str_Row;
  i, good: Integer;
  K, V: USystemString;
  Pair_: array[0..1] of USystemString;
begin
  Result := False;
  T.Clear_;
  Lines := Split_Lines_(Text_);
  if Length(Lines) < 2 then
      Exit;
  good := 0;
  for i := 0 to High(Lines) do
    if Split_KeyValue_(Lines[i], K, V) then
        Inc(good);
  if good < 2 then
      Exit;
  T.Kind := tkKeyValue;
  for i := 0 to High(Lines) do
    if Split_KeyValue_(Lines[i], K, V) then
      begin
        Pair_[0] := K;
        Pair_[1] := V;
        T.Add_Row_(Pair_);
      end;
  Result := T.Row_Count >= 2;
end;

function NLP_Parse_Table_Best_(const Text_: USystemString; out T: TNLP_Table;
  out Block_Index: Integer): Boolean;
var
  Lines, Cur, Blocks: TListPascalString;
  i, Best, Best_Score, Score: Integer;
  S: USystemString;
  Temp: TNLP_Table;

  procedure Close_Block_;
  begin
    if Cur.Count > 0 then
      begin
        Blocks.Add(Cur.Text);
        Cur.Clear;
      end;
  end;

begin
  T.Clear_;
  Block_Index := -1;
  Result := False;
  if NLP_Trim_(Text_) = '' then
      Exit;

  Lines := TListPascalString.Create;
  Cur := TListPascalString.Create;
  Blocks := TListPascalString.Create;
  Temp := TNLP_Table.Create_;
  try
    Lines.Text := string(Text_);
    Close_Block_;
    for i := 0 to Lines.Count - 1 do
      begin
        S := Lines[i];
        if NLP_Trim_(S) = '' then
            Close_Block_
        else
            Cur.Add(Lines[i]);
      end;
    Close_Block_;

    Best := -1;
    Best_Score := 0;
    for i := 0 to Blocks.Count - 1 do
      begin
        S := Blocks[i];
        if not NLP_Parse_Table_(S, Temp) then
            Continue;
        // only a real grid competes; a label list is the fallback, not the win
        if (Temp.Kind = tkKeyValue) or (Temp.Row_Count < 2) or (Temp.Col_Count < 2) then
            Continue;
        Score := Temp.Row_Count * Temp.Col_Count;
        if Score > Best_Score then
          begin
            Best_Score := Score;
            Best := i;
          end;
      end;

    if Best >= 0 then
      begin
        Block_Index := Best;
        S := Blocks[Best];
        Exit(NLP_Parse_Table_(S, T));
      end;
    // nothing tabular: keep the documented whole-text behaviour
    Result := NLP_Parse_Table_(Text_, T);
  finally
    Temp.Free;
    Blocks.Free;
    Cur.Free;
    Lines.Free;
  end;
end;
function NLP_Parse_Table_(const Text_: USystemString;
  out T: TNLP_Table): Boolean;
var
  Lines: TNLP_Str_Row;
  i, comma_ref, tab_ref, comma_hit, tab_hit: Integer;
  Same_Comma, Same_Tab: Boolean;
begin
  Result := False;
  T.Clear_;
  if NLP_Parse_Markdown_Table_(Text_, T) then
      Exit(True);

  // A delimiter is only a delimiter when every line has the same number of it.
  Lines := Split_Lines_(Text_);
  comma_ref := -1;
  tab_ref := -1;
  comma_hit := 0;
  tab_hit := 0;
  Same_Comma := True;
  Same_Tab := True;
  for i := 0 to High(Lines) do
    begin
      if NLP_Trim_(Lines[i]) = '' then
          Continue;
      if comma_ref < 0 then
          comma_ref := Count_Delim_(Lines[i], ',')
      else if Count_Delim_(Lines[i], ',') <> comma_ref then
          Same_Comma := False;
      if tab_ref < 0 then
          tab_ref := Count_Delim_(Lines[i], #9)
      else if Count_Delim_(Lines[i], #9) <> tab_ref then
          Same_Tab := False;
      if Count_Delim_(Lines[i], ',') > 0 then
          Inc(comma_hit);
      if Count_Delim_(Lines[i], #9) > 0 then
          Inc(tab_hit);
    end;

  if Same_Comma and (comma_ref >= 1) and (comma_hit >= 2) then
    if NLP_Parse_CSV_Table_(Text_, ',', T) and (T.Col_Count >= 2) then
      begin
        T.Header_ := Guess_Header_(T);
        Exit(True);
      end;
  if Same_Tab and (tab_ref >= 1) and (tab_hit >= 2) then
    if NLP_Parse_CSV_Table_(Text_, #9, T) and (T.Col_Count >= 2) then
      begin
        T.Header_ := Guess_Header_(T);
        Exit(True);
      end;

  if NLP_Parse_Aligned_Table_(Text_, T) then
      Exit(True);
  if NLP_Parse_KeyValue_Table_(Text_, T) then
      Exit(True);
  T.Clear_;
end;

end.
