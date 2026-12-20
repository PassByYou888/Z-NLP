(* ******************************************************************************
  * Z.NLP.Parse.Pattern - a small declarative pattern language for text
  *
  * The point of this unit: a caller should be able to say what a line looks
  * like once, in a string, and then run it over a million lines.  That is the
  * same promise Z.Parsing makes to a compiler - "here is the grammar, walk the
  * text" - except this grammar is written for Chinese and English prose, and
  * its vocabulary is the atoms of Z.NLP.Parse.Atom rather than identifiers and
  * operators.
  *
  * ===========================================================================
  * The language
  * ===========================================================================
  *   literal text        anything that is not syntax, matched as written
  *   %name               an atom: %num %int %amount %qty %pct %date %time
  *                       %dur %range %phone %tel %id %email %url %order
  *                       %code %han %word %ws %nl %any %punct %quoted
  *   [abc]  [a-z]  [^0-9]   a character class; \d \w \s \h also work inside
  *   ( ... )             grouping, no capture
  *   (?<name> ... )      named capture; the name is what a schema asks for
  *   a|b                 alternation
  *   *  +  ?             zero or more, one or more, optional (greedy)
  *   with a brace: a count, or a count range, or a count with an open end
  *   \x                  escape for a syntax character; \d \w \s \h are classes
  *   ^  $                anchors at the start and the end of the text
  *
  *   Note that '.' is an ordinary character here, not "any character": in
  *   Chinese invoices 45.5 is far more common than a wildcard.  Use %any when
  *   a wildcard is what you mean.
  *
  *   Example - one purchase order line (the any-atom takes a brace count of
  *   zero to eight, written as usual in this language):
  *     '订单(?<no>%order)' + any-with-brace-count 0,8 + '金额(?<amt>%amount)'
  *   matches   订单JD202611270001，应付金额1,234.50元
  *   and hands back  no = JD202611270001,  amt = 1234.5元 (Number 1234.5)
  *
  * ===========================================================================
  * How it runs
  * ===========================================================================
  *   The pattern string is parsed once into a tree and the tree is compiled
  *   into a flat instruction list - the classic backtracking virtual machine.
  *   A flat list is what makes the hard cases correct without special code:
  *   nesting, alternation inside repetition, and a greedy repeat that has to
  *   give characters back so that the rest of the pattern can match.  A hand
  *   written recursive matcher gets those wrong, and the wrongness shows up as
  *   a silently dropped field in production rather than as a test failure.
  *
  *   Because the machine backtracks, a match is the leftmost, then the longest
  *   for greedy quantifiers, and every capture reports the span on the path
  *   that actually succeeded - never a span from an abandoned attempt.
  *
  * ===========================================================================
  * Costs
  * ===========================================================================
  *   Compiling is cheap but not free; build a TNLP_Pattern once and keep it.
  *   Matching allocates nothing per step except stack growth, and a step
  *   budget turns a catastrophic pattern into a False instead of a hang.
  ****************************************************************************** *)
unit Z.NLP.Parse.Pattern;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}

interface

uses SysUtils, Z.Core, Z.PascalStrings, Z.UPascalStrings, Z.NLP.Parse.Core,
  Z.NLP.Parse.Atom;

const
  // A pattern may not use more than this many named captures.  Sixteen covers
  // every line format seen in the ticket set; more usually means the caller
  // should be splitting the text first.
  NLP_Max_Captures = 16;
  // Backtracking steps allowed for one match attempt.
  NLP_VM_Step_Limit = 200000;

type
  TNLP_Capture = record
    Name: USystemString;
    Start_: Integer;      // 1 based character index
    Len_: Integer;
    Raw: USystemString;   // exactly as written
    Norm: USystemString;  // canonical form when the capture is a single atom
    Kind: TNLP_ValueKind;
    Number: Double;
    Number2: Double;
    Unit_: USystemString;

    function Ok_: Boolean;
  end;

  TNLP_CaptureArray = array of TNLP_Capture;

  TNLP_Match = record
    Ok: Boolean;
    Start_: Integer;
    Len_: Integer;
    Raw: USystemString;        // the whole matched span
    Caps: TNLP_CaptureArray;   // in capture order, one entry per name used

    // The first capture that carries this name; False when absent or empty.
    function Find_(const Name_: USystemString; out C: TNLP_Capture): Boolean;
    // Capture Norm when there is one, otherwise its Raw; '' when absent.
    function Value_(const Name_: USystemString): USystemString;
    // Capture Number; 0 when absent.
    function Number_(const Name_: USystemString): Double;
    // Whole match when the pattern has no capture, first capture otherwise.
    function Main_: USystemString;
    function To_Text_: USystemString;
  end;

  TNLP_MatchArray = array of TNLP_Match;

  TNLP_Pattern = class
  private
    type
      TOpCode = (opLit, opClass, opAtom, opAny, opSplit, opJump, opCapStart,
        opCapEnd, opAnchorStart, opAnchorEnd, opAccept);
      TCharClass = record
        Negate: Boolean;
        Han, Digit, Latin, Word, Space, Punct: Boolean;
        Chars: USystemString;
        Range_Lo: USystemString;
        Range_Hi: USystemString;
      end;
      TInst = record
        Op: TOpCode;
        Lit: USystemString;
        CC: TCharClass;
        Atom: TNLP_AtomKind;
        X, Y: Integer;
        Slot: Integer;
      end;
      TNodeKind = (nkLit, nkClass, nkAtom, nkAny, nkSeq, nkAlt, nkRepeat,
        nkCapture, nkAnchorStart, nkAnchorEnd);
      TNode = class
        Kind: TNodeKind;
        Lit: USystemString;
        CC: TCharClass;
        Atom: TNLP_AtomKind;
        Kids: array of TNode;
        Min, Max: Integer;      // nkRepeat; Max < 0 is unbounded
        Slot: Integer;          // nkCapture
        destructor Destroy; override;
      end;
      TCapPair = record
        S, E: Integer;
      end;
      TCapState = array[0..NLP_Max_Captures - 1] of TCapPair;
      TFrame = record
        PC, Pos_: Integer;
        Caps: TCapState;
      end;
  private
    FCode: array of TInst;
    FCap_Names: array of USystemString;
    FCap_Atom: array of TNLP_AtomKind;
    FCap_Count: Integer;
    // atAny unless the whole pattern is a single atom, in which case the match
    // carries that atom's Norm / Number / Unit_ and not only its text.
    FBare_Atom: TNLP_AtomKind;
    FOk: Boolean;
    FError: USystemString;
    FSource: USystemString;
    FIgnore_Case: Boolean;
    FSrc: USystemString;
    FSrc_Pos: Integer;
    // compiler
    procedure Build_;
    function Parse_Alt_: TNode;
    function Parse_Seq_: TNode;
    function Parse_Item_: TNode;
    function Parse_Atom_: TNode;
    function Parse_Class_: TNode;
    function Parse_Quant_(const N: TNode): TNode;   // wraps, may return N unchanged
    function Fail_(const Msg_: USystemString): TNode;
    procedure Emit_(const Inst_: TInst);
    function Here_: Integer;
    procedure Compile_Node_(const N: TNode);
    procedure Patch_(const At_, Target: Integer; const Second: Boolean);
    function New_Lit_(const Text_: USystemString): TNode;
    // runtime
    function Run_(const Text_: USystemString; const From: Integer;
      out M: TNLP_Match): Boolean;
  public
    constructor Create_(const Pattern_: USystemString);
    destructor Destroy; override;

    // Match starting exactly at Start (1 based).
    function Match_(const Text_: USystemString; const Start_: Integer;
      out M: TNLP_Match): Boolean; overload;
    // Search for the first match at or after From.
    function Find_From_(const Text_: USystemString; const From: Integer;
      out M: TNLP_Match): Boolean;
    function Find_(const Text_: USystemString; out M: TNLP_Match): Boolean;
    // Every non overlapping match, left to right.
    function Find_All_(const Text_: USystemString; out Items: TNLP_MatchArray;
      const Max_Items: Integer = 0): Integer;

    // The compiled program, for a trace or a test: one instruction per line.
    function Dump_: USystemString;
    // Number of instructions; 0 when compiling failed.
    function Code_Count_: Integer;
    property Ok_: Boolean read FOk;
    // atAny unless the pattern is exactly one atom such as %amount
    property Bare_Atom_: TNLP_AtomKind read FBare_Atom;
    property Error_: USystemString read FError;
    property Source_: USystemString read FSource;
    // ASCII literals and word atoms compare case folded when True (default).
    property Ignore_Case: Boolean read FIgnore_Case write FIgnore_Case;
    property Capture_Count_: Integer read FCap_Count;
    function Capture_Name_(const Index: Integer): USystemString;
  end;

// One shot helpers.  They compile, match and free; use a TNLP_Pattern object
// when the same rule runs over many texts.
function NLP_Pattern_Match_(const Pattern_, Text_: USystemString;
  out M: TNLP_Match): Boolean;
function NLP_Pattern_Find_All_(const Pattern_, Text_: USystemString;
  out Items: TNLP_MatchArray; const Max_Items: Integer = 0): Integer;

const
  // Reported by the compiler when a pattern cannot be built.
  NLP_Pattern_Error_Open_Group = 'unclosed group';
  NLP_Pattern_Error_Open_Class = 'unclosed character class';
  NLP_Pattern_Error_Empty_Atom = 'unknown %atom';
  NLP_Pattern_Error_Empty_Class = 'empty character class';
  NLP_Pattern_Error_Too_Many_Captures = 'too many captures';
  NLP_Pattern_Error_Bad_Repeat = 'bad repetition count';
  NLP_Pattern_Error_Dangling_Escape = 'dangling escape';

implementation

{ -------------------------------------------------------------------------- }
{ records                                                                    }
{ -------------------------------------------------------------------------- }

function TNLP_Capture.Ok_: Boolean;
begin
  Result := Len_ > 0;
end;

function TNLP_Match.Find_(const Name_: USystemString; out C: TNLP_Capture): Boolean;
var
  i: Integer;
begin
  for i := 0 to High(Caps) do
      if (Caps[i].Name = Name_) and (Caps[i].Len_ > 0) then
        begin
          C := Caps[i];
          Exit(True);
        end;
  C := Default(TNLP_Capture);
  Result := False;
end;

function TNLP_Match.Value_(const Name_: USystemString): USystemString;
var
  C: TNLP_Capture;
begin
  if Find_(Name_, C) then
    begin
      if C.Norm <> '' then
          Result := C.Norm
      else
          Result := C.Raw;
    end
  else
      Result := '';
end;

function TNLP_Match.Number_(const Name_: USystemString): Double;
var
  C: TNLP_Capture;
begin
  if Find_(Name_, C) then
      Result := C.Number
  else
      Result := 0;
end;

function TNLP_Match.Main_: USystemString;
var
  C: TNLP_Capture;
begin
  if (Length(Caps) > 0) and Find_(Caps[0].Name, C) then
    begin
      if C.Norm <> '' then
          Result := C.Norm
      else
          Result := C.Raw;
    end
  else
      Result := Raw;
end;

function TNLP_Match.To_Text_: USystemString;
var
  i: Integer;
begin
  Result := 'match @' + IntToStr(Start_) + '+' + IntToStr(Len_) + ' "' + Raw + '"';
  for i := 0 to High(Caps) do
      Result := Result + ' | ' + Caps[i].Name + '=' + Caps[i].Norm;
end;

{ -------------------------------------------------------------------------- }
{ helpers                                                                    }
{ -------------------------------------------------------------------------- }

function Is_Syntax_(const C: USystemChar): Boolean;
var
  v: Integer;
begin
  v := Ord(C);
  // '.' , '<' and '>' are deliberately NOT syntax: they are far more common as
  // text than as operators here (45.5, <订单>), and %any covers "any character".
  Result := (v = 40) or (v = 41) or (v = 91) or (v = 93) or (v = 124) or
    (v = 42) or (v = 43) or (v = 63) or (v = 123) or (v = 125) or
    (v = 92) or (v = 37) or (v = 94) or (v = 36);
end;

// True when the character at P is followed by a quantifier, which means that
// character must become an atom of its own instead of joining a literal run.
function Is_Quant_After_(const S: USystemString; const P: Integer): Boolean;
var
  v: Integer;
begin
  Result := False;
  if (P < 1) or (P >= Length(S)) then
      Exit;
  v := Ord(S[P + 1]);
  Result := (v = 42) or (v = 43) or (v = 63) or (v = 123);
end;

function Clone_Class_(const CC: TNLP_Pattern.TCharClass): TNLP_Pattern.TCharClass;
begin
  Result := CC;
end;

function Class_Match_(const CC: TNLP_Pattern.TCharClass; const C: USystemChar;
  const Ignore_Case: Boolean): Boolean;
var
  i: Integer;
  v, a, b: Integer;
  Hit: Boolean;
  ch: USystemChar;
begin
  Hit := False;
  if CC.Han and NLP_Is_Han_(C) then
      Hit := True;
  if (not Hit) and CC.Digit and NLP_Is_Digit_(C) then
      Hit := True;
  if (not Hit) and CC.Latin and NLP_Is_Latin_(C) then
      Hit := True;
  if (not Hit) and CC.Word and NLP_Is_Word_Char_(C) then
      Hit := True;
  if (not Hit) and CC.Space and (NLP_Is_Space_(C) or NLP_Is_Newline_(C)) then
      Hit := True;
  if (not Hit) and CC.Punct and NLP_Is_Punct_(C) then
      Hit := True;
  if not Hit then
    begin
      for i := 1 to Length(CC.Chars) do
        begin
          ch := CC.Chars[i];
          if ch = C then
            begin
              Hit := True;
              Break;
            end;
          // Fold ASCII so that [a-z] also covers A-Z under Ignore_Case.
          if Ignore_Case and (Ord(ch) < 128) and (Ord(C) < 128) then
            begin
              a := Ord(ch);
              b := Ord(C);
              if (a >= 65) and (a <= 90) then
                  a := a + 32;
              if (b >= 65) and (b <= 90) then
                  b := b + 32;
              if a = b then
                begin
                  Hit := True;
                  Break;
                end;
            end;
        end;
    end;
  if (not Hit) and (Length(CC.Range_Lo) > 0) then
    begin
      v := Ord(C);
      for i := 1 to Length(CC.Range_Lo) do
        begin
          a := Ord(CC.Range_Lo[i]);
          b := Ord(CC.Range_Hi[i]);
          if (v >= a) and (v <= b) then
            begin
              Hit := True;
              Break;
            end;
        end;
    end;
  if CC.Negate then
      Result := not Hit
  else
      Result := Hit;
end;

function Is_Ident_Char_(const C: USystemChar): Boolean;
begin
  Result := NLP_Is_Word_Char_(C) or NLP_Is_Han_(C);
end;

{ -------------------------------------------------------------------------- }
{ TNLP_Pattern.TNode                                                         }
{ -------------------------------------------------------------------------- }

destructor TNLP_Pattern.TNode.Destroy;
var
  i: Integer;
begin
  for i := 0 to High(Kids) do
      Kids[i].Free;
  SetLength(Kids, 0);
  inherited Destroy;
end;

{ -------------------------------------------------------------------------- }
{ compiler                                                                   }
{ -------------------------------------------------------------------------- }

constructor TNLP_Pattern.Create_(const Pattern_: USystemString);
begin
  inherited Create;
  FSrc := Pattern_;
  FSrc_Pos := 1;
  // English keywords in forms are written in whatever case the clerk felt like;
  // matching case-insensitively by default is the useful default here.
  FIgnore_Case := True;
  Build_;
end;

// Compiling lives in a procedure, not in the constructor, on purpose: FPC frees
// the instance when a constructor hits Exit, so a pattern error reported by an
// early Exit would free the object the caller is still about to read.
procedure TNLP_Pattern.Build_;
var
  Root: TNode;
begin
  if FSrc = '' then
    begin
      FError := 'empty pattern';
      Exit;
    end;
  Root := Parse_Alt_;
  if Root = nil then
      Exit;
  try
    if FSrc_Pos <= Length(FSrc) then
      begin
        // A stray ')' is the usual cause, and it must not be ignored: a rule
        // that silently drops its tail would still match, just wrongly.
        FError := 'unexpected "' + FSrc[FSrc_Pos] + '" at ' + IntToStr(FSrc_Pos);
        Exit;
      end;
    if Root.Kind = nkAtom then
        FBare_Atom := Root.Atom;
    Compile_Node_(Root);
    Emit_(default(TInst));
    FCode[High(FCode)].Op := opAccept;
    FOk := True;
  finally
    Root.Free;
  end;
end;
destructor TNLP_Pattern.Destroy;
begin
  SetLength(FCode, 0);
  SetLength(FCap_Names, 0);
  SetLength(FCap_Atom, 0);
  inherited Destroy;
end;

function TNLP_Pattern.Fail_(const Msg_: USystemString): TNode;
begin
  if FError = '' then
      FError := Msg_;
  Result := nil;
end;

function TNLP_Pattern.New_Lit_(const Text_: USystemString): TNode;
begin
  Result := TNode.Create;
  Result.Kind := nkLit;
  Result.Lit := Text_;
end;

function TNLP_Pattern.Parse_Alt_: TNode;
var
  First, Part: TNode;
begin
  First := Parse_Seq_;
  if First = nil then
      Exit(nil);
  while (FSrc_Pos <= Length(FSrc)) and (FSrc[FSrc_Pos] = '|') do
    begin
      Inc(FSrc_Pos);
      Part := Parse_Seq_;
      if Part = nil then
        begin
          First.Free;
          Exit(nil);
        end;
      if First.Kind <> nkAlt then
        begin
          // The first '|' turns the left side into an alternation node; later
          // bars append to it, so a|b|c stays flat instead of nesting.
          Result := TNode.Create;
          Result.Kind := nkAlt;
          SetLength(Result.Kids, 2);
          Result.Kids[0] := First;
          Result.Kids[1] := Part;
          First := Result;
        end
      else
        begin
          SetLength(First.Kids, Length(First.Kids) + 1);
          First.Kids[High(First.Kids)] := Part;
        end;
    end;
  Result := First;
end;

function TNLP_Pattern.Parse_Seq_: TNode;
var
  Item: TNode;
  List: array of TNode;
  n: Integer;
begin
  n := 0;
  SetLength(List, 0);
  while FSrc_Pos <= Length(FSrc) do
    begin
      if (FSrc[FSrc_Pos] = '|') or (FSrc[FSrc_Pos] = ')') then
          Break;
      Item := Parse_Item_;
      if Item = nil then
        begin
          while n > 0 do
            begin
              Dec(n);
              List[n].Free;
            end;
          Exit(nil);
        end;
      SetLength(List, n + 1);
      List[n] := Item;
      Inc(n);
    end;
  if n = 0 then
    begin
      Result := TNode.Create;
      Result.Kind := nkSeq;
      Exit;
    end;
  if n = 1 then
      Exit(List[0]);
  Result := TNode.Create;
  Result.Kind := nkSeq;
  SetLength(Result.Kids, n);
  while n > 0 do
    begin
      Dec(n);
      Result.Kids[n] := List[n];
    end;
end;

function TNLP_Pattern.Parse_Item_: TNode;
var
  N: TNode;
begin
  N := Parse_Atom_;
  if N = nil then
      Exit(nil);
  Result := Parse_Quant_(N);
end;

// Reads a repetition count after '{'.  Returns False when the text after the
// brace is not a count, in which case the brace was a literal.
function Read_Count_(const S: USystemString; var P: Integer; out V: Integer): Boolean;
var
  i, d, n: Integer;
begin
  V := 0;
  i := P;
  n := 0;
  while (i <= Length(S)) and (NLP_Digit_Value_(S[i]) >= 0) do
    begin
      d := NLP_Digit_Value_(S[i]);
      V := V * 10 + d;
      Inc(n);
      Inc(i);
    end;
  Result := n > 0;
  if Result then
      P := i;
end;

function TNLP_Pattern.Parse_Quant_(const N: TNode): TNode;
var
  Min_, Max_: Integer;
  p: Integer;
  Wrap: TNode;
begin
  Result := N;
  if FSrc_Pos > Length(FSrc) then
      Exit;
  case Ord(FSrc[FSrc_Pos]) of
    42:   // *
      begin
        Inc(FSrc_Pos);
        Wrap := TNode.Create;
        Wrap.Kind := nkRepeat;
        Wrap.Min := 0;
        Wrap.Max := -1;
        SetLength(Wrap.Kids, 1);
        Wrap.Kids[0] := N;
        Exit(Wrap);
      end;
    43:   // +
      begin
        Inc(FSrc_Pos);
        Wrap := TNode.Create;
        Wrap.Kind := nkRepeat;
        Wrap.Min := 1;
        Wrap.Max := -1;
        SetLength(Wrap.Kids, 1);
        Wrap.Kids[0] := N;
        Exit(Wrap);
      end;
    63:   // ?
      begin
        Inc(FSrc_Pos);
        Wrap := TNode.Create;
        Wrap.Kind := nkRepeat;
        Wrap.Min := 0;
        Wrap.Max := 1;
        SetLength(Wrap.Kids, 1);
        Wrap.Kids[0] := N;
        Exit(Wrap);
      end;
    123:  // {
      begin
        p := FSrc_Pos + 1;
        if not Read_Count_(FSrc, p, Min_) then
            Exit;   // a brace that is not a count is a literal brace
        Max_ := Min_;
        if (p <= Length(FSrc)) and (Ord(FSrc[p]) = 44) then   // ,
          begin
            Inc(p);
            if (p <= Length(FSrc)) and (Ord(FSrc[p]) = 125) then
                Max_ := -1
            else if not Read_Count_(FSrc, p, Max_) then
              begin
                Fail_(NLP_Pattern_Error_Bad_Repeat);
                N.Free;
                Exit(nil);
              end;
          end;
        if (p > Length(FSrc)) or (Ord(FSrc[p]) <> 125) then
          begin
            // Not a repetition after all: leave the brace as literal text.
            Exit;
          end;
        if (Max_ >= 0) and (Max_ < Min_) then
          begin
            Fail_(NLP_Pattern_Error_Bad_Repeat);
            N.Free;
            Exit(nil);
          end;
        Inc(p);            // past }
        FSrc_Pos := p;
        Wrap := TNode.Create;
        Wrap.Kind := nkRepeat;
        Wrap.Min := Min_;
        Wrap.Max := Max_;
        SetLength(Wrap.Kids, 1);
        Wrap.Kids[0] := N;
        Exit(Wrap);
      end;
  end;
end;

function TNLP_Pattern.Parse_Atom_: TNode;
var
  C: USystemChar;
  Start_: Integer;
  Name_: USystemString;
  N: TNode;
begin
  Result := nil;
  if FSrc_Pos > Length(FSrc) then
      Exit(Fail_('pattern ends early'));
  C := FSrc[FSrc_Pos];

  if Ord(C) = 40 then    // (
    begin
      Inc(FSrc_Pos);
      if (FSrc_Pos + 2 <= Length(FSrc)) and (FSrc[FSrc_Pos] = '?') and
        (FSrc[FSrc_Pos + 1] = '<') then
        begin
          // (?<name> ... )
          Inc(FSrc_Pos, 2);
          Start_ := FSrc_Pos;
          while (FSrc_Pos <= Length(FSrc)) and (FSrc[FSrc_Pos] <> '>') do
              Inc(FSrc_Pos);
          if FSrc_Pos > Length(FSrc) then
              Exit(Fail_('capture name is not closed'));
          Name_ := Copy(FSrc, Start_, FSrc_Pos - Start_);
          Inc(FSrc_Pos);   // past >
          if FCap_Count >= NLP_Max_Captures then
              Exit(Fail_(NLP_Pattern_Error_Too_Many_Captures));
          N := Parse_Alt_;
          if N = nil then
              Exit(nil);
          if (FSrc_Pos > Length(FSrc)) or (Ord(FSrc[FSrc_Pos]) <> 41) then
            begin
              N.Free;
              Exit(Fail_(NLP_Pattern_Error_Open_Group));
            end;
          Inc(FSrc_Pos);   // past )
          Result := TNode.Create;
          Result.Kind := nkCapture;
          Result.Slot := FCap_Count;
          SetLength(Result.Kids, 1);
          Result.Kids[0] := N;
          SetLength(FCap_Names, FCap_Count + 1);
          SetLength(FCap_Atom, FCap_Count + 1);
          FCap_Names[FCap_Count] := Name_;
          // A capture that covers exactly one atom keeps the atom's value, so
          // (?<amt>%amount) reports 1234.5 and 元 rather than only its text.
          if N.Kind = nkAtom then
              FCap_Atom[FCap_Count] := N.Atom
          else
              FCap_Atom[FCap_Count] := atAny;
          Inc(FCap_Count);
          Exit;
        end;
      // plain group
      N := Parse_Alt_;
      if N = nil then
          Exit(nil);
      if (FSrc_Pos > Length(FSrc)) or (Ord(FSrc[FSrc_Pos]) <> 41) then
        begin
          N.Free;
          Exit(Fail_(NLP_Pattern_Error_Open_Group));
        end;
      Inc(FSrc_Pos);
      Exit(N);
    end;

  if Ord(C) = 91 then    // [
    begin
      Result := Parse_Class_;
      Exit;
    end;

  if Ord(C) = 37 then    // %
    begin
      Inc(FSrc_Pos);
      Start_ := FSrc_Pos;
      while (FSrc_Pos <= Length(FSrc)) and Is_Ident_Char_(FSrc[FSrc_Pos]) do
          Inc(FSrc_Pos);
      Name_ := Copy(FSrc, Start_, FSrc_Pos - Start_);
      N := TNode.Create;
      N.Kind := nkAtom;
      if (Name_ = '') or not NLP_Atom_Kind_Of_(Name_, N.Atom) then
        begin
          N.Free;
          Exit(Fail_(NLP_Pattern_Error_Empty_Atom + ': %' + Name_));
        end;
      Exit(N);
    end;

  if Ord(C) = 92 then    // backslash
    begin
      Inc(FSrc_Pos);
      if FSrc_Pos > Length(FSrc) then
          Exit(Fail_(NLP_Pattern_Error_Dangling_Escape));
      C := FSrc[FSrc_Pos];
      Inc(FSrc_Pos);
      case Ord(C) of
        100: N := TNode.Create;   // \d
        119: N := TNode.Create;
        115: N := TNode.Create;
        104: N := TNode.Create;
      else
        Exit(New_Lit_(C));
      end;
      N.Kind := nkClass;
      case Ord(C) of
        100: N.CC.Digit := True;
        119: N.CC.Word := True;
        115: N.CC.Space := True;
        104: N.CC.Han := True;
      end;
      Exit(N);
    end;


  if Ord(C) = 94 then    // ^
    begin
      Inc(FSrc_Pos);
      N := TNode.Create;
      N.Kind := nkAnchorStart;
      Exit(N);
    end;

  if Ord(C) = 36 then    // $
    begin
      Inc(FSrc_Pos);
      N := TNode.Create;
      N.Kind := nkAnchorEnd;
      Exit(N);
    end;

  if Ord(C) = 123 then   // a lone brace that is not a count
    begin
      Inc(FSrc_Pos);
      Exit(New_Lit_(C));
    end;

  // A run of ordinary characters becomes one literal instruction.
  Start_ := FSrc_Pos;
  while (FSrc_Pos <= Length(FSrc)) and not Is_Syntax_(FSrc[FSrc_Pos]) do
    begin
      // A quantifier binds to one atom, not to the whole run: in "ab?" the '?'
      // belongs to the 'b'.  Stop the run so the last char can be picked up as
      // its own atom by the next item.
      if (FSrc_Pos > Start_) and Is_Quant_After_(FSrc, FSrc_Pos) then
          Break;
      Inc(FSrc_Pos);
    end;
  Result := New_Lit_(Copy(FSrc, Start_, FSrc_Pos - Start_));
end;

function TNLP_Pattern.Parse_Class_: TNode;
var
  C, Lo, Hi: USystemChar;
  N: TNode;
  Neg: Boolean;
  Empty: Boolean;
begin
  Result := nil;
  Inc(FSrc_Pos);   // past [
  Neg := False;
  if (FSrc_Pos <= Length(FSrc)) and (Ord(FSrc[FSrc_Pos]) = 94) then
    begin
      Neg := True;
      Inc(FSrc_Pos);
    end;
  N := TNode.Create;
  N.Kind := nkClass;
  N.CC.Negate := Neg;
  Empty := True;
  while FSrc_Pos <= Length(FSrc) do
    begin
      C := FSrc[FSrc_Pos];
      if Ord(C) = 93 then   // ]
        begin
          Inc(FSrc_Pos);
          if Empty then
            begin
              N.Free;
              Exit(Fail_(NLP_Pattern_Error_Empty_Class));
            end;
          Exit(N);
        end;
      Empty := False;
      if Ord(C) = 92 then
        begin
          Inc(FSrc_Pos);
          if FSrc_Pos > Length(FSrc) then
            begin
              N.Free;
              Exit(Fail_(NLP_Pattern_Error_Open_Class));
            end;
          C := FSrc[FSrc_Pos];
          Inc(FSrc_Pos);
          case Ord(C) of
            100: N.CC.Digit := True;
            119: N.CC.Word := True;
            115: N.CC.Space := True;
            104: N.CC.Han := True;
          else
            N.CC.Chars := N.CC.Chars + C;
          end;
          Continue;
        end;
      // range: a-z
      if (FSrc_Pos + 2 <= Length(FSrc)) and (Ord(FSrc[FSrc_Pos + 1]) = 45) and
        (Ord(FSrc[FSrc_Pos + 2]) <> 93) then
        begin
          Lo := C;
          Hi := FSrc[FSrc_Pos + 2];
          Inc(FSrc_Pos, 3);
          N.CC.Range_Lo := N.CC.Range_Lo + Lo;
          N.CC.Range_Hi := N.CC.Range_Hi + Hi;
          Continue;
        end;
      N.CC.Chars := N.CC.Chars + C;
      Inc(FSrc_Pos);
    end;
  // Ran off the end without a closing bracket.  Fail_ returns nil; the result
  // must be assigned through it, or the caller reads an uninitialised pointer.
  N.Free;
  Result := Fail_(NLP_Pattern_Error_Open_Class);
end;

function TNLP_Pattern.Here_: Integer;
begin
  Result := Length(FCode);
end;

procedure TNLP_Pattern.Emit_(const Inst_: TInst);
var
  n: Integer;
begin
  n := Length(FCode);
  SetLength(FCode, n + 1);
  FCode[n] := Inst_;
end;

procedure TNLP_Pattern.Patch_(const At_, Target: Integer; const Second: Boolean);
begin
  if (At_ < 0) or (At_ > High(FCode)) then
      Exit;
  if Second then
      FCode[At_].Y := Target
  else
      FCode[At_].X := Target;
end;

procedure TNLP_Pattern.Compile_Node_(const N: TNode);
var
  i, k, sp, before, jmp: Integer;
  Inst: TInst;
  Splits: array of Integer;
begin
  if N = nil then
      Exit;
  case N.Kind of
    nkLit:
      begin
        Inst := default(TInst);
        Inst.Op := opLit;
        Inst.Lit := N.Lit;
        Emit_(Inst);
      end;
    nkClass:
      begin
        Inst := default(TInst);
        Inst.Op := opClass;
        Inst.CC := Clone_Class_(N.CC);
        Emit_(Inst);
      end;
    nkAtom:
      begin
        Inst := default(TInst);
        Inst.Op := opAtom;
        Inst.Atom := N.Atom;
        Emit_(Inst);
      end;
    nkAny:
      begin
        Inst := default(TInst);
        Inst.Op := opAny;
        Emit_(Inst);
      end;
    nkAnchorStart:
      begin
        Inst := default(TInst);
        Inst.Op := opAnchorStart;
        Emit_(Inst);
      end;
    nkAnchorEnd:
      begin
        Inst := default(TInst);
        Inst.Op := opAnchorEnd;
        Emit_(Inst);
      end;
    nkSeq:
      begin
        for i := 0 to High(N.Kids) do
            Compile_Node_(N.Kids[i]);
      end;
    nkAlt:
      begin
        SetLength(Splits, 0);
        for i := 0 to High(N.Kids) - 1 do
          begin
            Inst := default(TInst);
            Inst.Op := opSplit;
            sp := Here_;
            Inst.X := sp + 1;
            Inst.Y := 0;
            Emit_(Inst);
            Compile_Node_(N.Kids[i]);
            Inst := default(TInst);
            Inst.Op := opJump;
            Inst.X := 0;
            jmp := Here_;
            Emit_(Inst);
            Patch_(sp, Here_, True);   // the next branch starts here
            SetLength(Splits, Length(Splits) + 1);
            Splits[High(Splits)] := jmp;
          end;
        Compile_Node_(N.Kids[High(N.Kids)]);
        for i := 0 to High(Splits) do
          begin
            // X holds a target for a jump, Y for a split: the flag says which.
            if FCode[Splits[i]].Op = opJump then
                Patch_(Splits[i], Here_, False)
            else
                Patch_(Splits[i], Here_, True);
          end;
      end;
    nkCapture:
      begin
        Inst := default(TInst);
        Inst.Op := opCapStart;
        Inst.Slot := N.Slot;
        Emit_(Inst);
        Compile_Node_(N.Kids[0]);
        Inst := default(TInst);
        Inst.Op := opCapEnd;
        Inst.Slot := N.Slot;
        Emit_(Inst);
      end;
    nkRepeat:
      begin
        before := Here_;
        if (N.Max < 0) then
          begin
            // The mandatory copies first, then a star around one more copy.
            for k := 1 to N.Min do
                Compile_Node_(N.Kids[0]);
            Inst := default(TInst);
            Inst.Op := opSplit;
            sp := Here_;
            Inst.X := sp + 1;
            Inst.Y := 0;
            Emit_(Inst);
            Compile_Node_(N.Kids[0]);
            if Here_ = sp + 1 then
              begin
                // The body compiles to nothing; a loop around it would spin
                // forever, so drop the split and keep the mandatory copies.
                SetLength(FCode, sp);
                Exit;
              end;
            Inst := default(TInst);
            Inst.Op := opJump;
            Inst.X := sp;
            Emit_(Inst);
            Patch_(sp, Here_, True);
          end
        else
          begin
            for k := 1 to N.Min do
                Compile_Node_(N.Kids[0]);
            SetLength(Splits, 0);
            for k := 1 to N.Max - N.Min do
              begin
                Inst := default(TInst);
                Inst.Op := opSplit;
                sp := Here_;
                Inst.X := sp + 1;
                Inst.Y := 0;
                Emit_(Inst);
                SetLength(Splits, Length(Splits) + 1);
                Splits[High(Splits)] := sp;
                Compile_Node_(N.Kids[0]);
              end;
            for k := 0 to High(Splits) do
                Patch_(Splits[k], Here_, True);
          end;
      end;
  end;
end;

{ -------------------------------------------------------------------------- }
{ virtual machine                                                            }
{ -------------------------------------------------------------------------- }

function TNLP_Pattern.Run_(const Text_: USystemString; const From: Integer;
  out M: TNLP_Match): Boolean;
var
  Stack: array of TFrame;
  Top: Integer;
  Caps: TCapState;
  PC, Pos_, Steps, i: Integer;
  Inst: TInst;
  V: TNLP_Value;
  Failed: Boolean;
  Ch: USystemChar;
  C: TNLP_Capture;
  L: Integer;
begin
  M := Default(TNLP_Match);
  Result := False;
  if (not FOk) or (Length(FCode) = 0) then
      Exit;
  L := Length(Text_);
  if (From < 1) or (From > L + 1) then
      Exit;

  for i := 0 to NLP_Max_Captures - 1 do
    begin
      Caps[i].S := 0;
      Caps[i].E := 0;
    end;
  SetLength(Stack, 0);
  Top := 0;
  PC := 0;
  Pos_ := From;
  Steps := 0;

  while True do
    begin
      Inst := FCode[PC];
      Failed := False;
      case Inst.Op of
        opLit:
          begin
            if not NLP_Match_Lit_(Text_, Pos_, Inst.Lit, FIgnore_Case) then
                Failed := True
            else
                Inc(Pos_, Length(Inst.Lit));
            Inc(PC);
          end;
        opClass:
          begin
            if Pos_ > L then
                Failed := True
            else if not Class_Match_(Inst.CC, Text_[Pos_], FIgnore_Case) then
                Failed := True
            else
                Inc(Pos_);
            Inc(PC);
          end;
        opAny:
          begin
            if Pos_ > L then
                Failed := True
            else
                Inc(Pos_);
            Inc(PC);
          end;
        opAtom:
          begin
            if NLP_Atom_Scan_(Inst.Atom, Text_, Pos_, V) then
              begin
                Inc(Pos_, V.Len);
                Inc(PC);
              end
            else
                Failed := True;
          end;
        opAnchorStart:
          begin
            if Pos_ <> 1 then
                Failed := True
            else
                Inc(PC);
          end;
        opAnchorEnd:
          begin
            if Pos_ <> L + 1 then
                Failed := True
            else
                Inc(PC);
          end;
        opSplit:
          begin
            // Prefer X (greedy); the other branch waits on the stack.
            Inc(Top);
            SetLength(Stack, Top);
            Stack[Top - 1].PC := Inst.Y;
            Stack[Top - 1].Pos_ := Pos_;
            Stack[Top - 1].Caps := Caps;
            PC := Inst.X;
          end;
        opJump:
          PC := Inst.X;
        opCapStart:
          begin
            Caps[Inst.Slot].S := Pos_;
            Caps[Inst.Slot].E := 0;
            Inc(PC);
          end;
        opCapEnd:
          begin
            Caps[Inst.Slot].E := Pos_;
            Inc(PC);
          end;
        opAccept:
          begin
            M.Ok := True;
            M.Start_ := From;
            M.Len_ := Pos_ - From;
            M.Raw := NLP_Slice_(Text_, From, Pos_ - From);
            SetLength(M.Caps, FCap_Count);
            for i := 0 to FCap_Count - 1 do
              begin
                C := Default(TNLP_Capture);
                C.Name := FCap_Names[i];
                if (Caps[i].S > 0) and (Caps[i].E >= Caps[i].S) then
                  begin
                    C.Start_ := Caps[i].S;
                    C.Len_ := Caps[i].E - Caps[i].S;
                    C.Raw := NLP_Slice_(Text_, C.Start_, C.Len_);
                    C.Norm := C.Raw;
                    C.Kind := vkText;
                    // A capture that is exactly one atom re-reads it here, so
                    // a field value carries the number and the unit and not
                    // only the characters.
                    if (FCap_Atom[i] <> atAny) and (C.Len_ > 0) then
                      begin
                        if NLP_Atom_Scan_(FCap_Atom[i], Text_, C.Start_, V) and
                          (V.Len = C.Len_) then
                          begin
                            C.Kind := V.Kind;
                            C.Norm := V.Norm;
                            C.Number := V.Number;
                            C.Number2 := V.Number2;
                            C.Unit_ := V.Unit_;
                          end;
                      end;
                  end;
                M.Caps[i] := C;
              end;
            Exit(True);
          end;
      end;

      if Failed then
        begin
          if Top = 0 then
              Exit(False);
          Dec(Top);
          PC := Stack[Top].PC;
          Pos_ := Stack[Top].Pos_;
          Caps := Stack[Top].Caps;
          SetLength(Stack, Top);
        end;

      Inc(Steps);
      if Steps > NLP_VM_Step_Limit then
          Exit(False);
    end;
end;

function TNLP_Pattern.Match_(const Text_: USystemString; const Start_: Integer;
  out M: TNLP_Match): Boolean;
begin
  Result := Run_(Text_, Start_, M);
end;

function TNLP_Pattern.Find_From_(const Text_: USystemString; const From: Integer;
  out M: TNLP_Match): Boolean;
var
  i, L: Integer;
begin
  M := Default(TNLP_Match);
  Result := False;
  L := Length(Text_);
  i := From;
  if i < 1 then
      i := 1;
  while i <= L do
    begin
      if Run_(Text_, i, M) then
          Exit(True);
      Inc(i);
    end;
end;

function TNLP_Pattern.Find_(const Text_: USystemString; out M: TNLP_Match): Boolean;
begin
  Result := Find_From_(Text_, 1, M);
end;

function TNLP_Pattern.Find_All_(const Text_: USystemString;
  out Items: TNLP_MatchArray; const Max_Items: Integer): Integer;
var
  M: TNLP_Match;
  p, n: Integer;
begin
  SetLength(Items, 0);
  n := 0;
  p := 1;
  while p <= Length(Text_) do
    begin
      if not Find_From_(Text_, p, M) then
          Break;
      Inc(n);
      SetLength(Items, n);
      Items[n - 1] := M;
      if (Max_Items > 0) and (n >= Max_Items) then
          Break;
      if M.Len_ > 0 then
          p := M.Start_ + M.Len_
      else
          p := M.Start_ + 1;   // an empty match must still advance
    end;
  Result := n;
end;

function TNLP_Pattern.Code_Count_: Integer;
begin
  Result := Length(FCode);
end;

function TNLP_Pattern.Capture_Name_(const Index: Integer): USystemString;
begin
  if (Index >= 0) and (Index < FCap_Count) then
      Result := FCap_Names[Index]
  else
      Result := '';
end;

function TNLP_Pattern.Dump_: USystemString;
var
  i: Integer;
  Line_: USystemString;
begin
  Result := '';
  for i := 0 to High(FCode) do
    begin
      Line_ := IntToStr(i) + '  ';
      case FCode[i].Op of
        opLit: Line_ := Line_ + 'lit     "' + FCode[i].Lit + '"';
        opClass: Line_ := Line_ + 'class';
        opAtom: Line_ := Line_ + 'atom    %' + NLP_Atom_Name_(FCode[i].Atom);
        opAny: Line_ := Line_ + 'any';
        opSplit: Line_ := Line_ + 'split   ' + IntToStr(FCode[i].X) + ' ' +
            IntToStr(FCode[i].Y);
        opJump: Line_ := Line_ + 'jump    ' + IntToStr(FCode[i].X);
        opCapStart: Line_ := Line_ + 'cap<    ' + FCap_Names[FCode[i].Slot];
        opCapEnd: Line_ := Line_ + 'cap>    ' + FCap_Names[FCode[i].Slot];
        opAnchorStart: Line_ := Line_ + 'anchor  ^';
        opAnchorEnd: Line_ := Line_ + 'anchor  $';
        opAccept: Line_ := Line_ + 'accept';
      end;
      Result := Result + Line_ + #13#10;
    end;
end;

function NLP_Pattern_Match_(const Pattern_, Text_: USystemString;
  out M: TNLP_Match): Boolean;
var
  P: TNLP_Pattern;
begin
  P := TNLP_Pattern.Create_(Pattern_);
  try
    if not P.Ok_ then
      begin
        M := Default(TNLP_Match);
        Exit(False);
      end;
    Result := P.Find_(Text_, M);
  finally
    P.Free;
  end;
end;

function NLP_Pattern_Find_All_(const Pattern_, Text_: USystemString;
  out Items: TNLP_MatchArray; const Max_Items: Integer): Integer;
var
  P: TNLP_Pattern;
begin
  SetLength(Items, 0);
  P := TNLP_Pattern.Create_(Pattern_);
  try
    if not P.Ok_ then
        Exit(0);
    Result := P.Find_All_(Text_, Items, Max_Items);
  finally
    P.Free;
  end;
end;

end.
