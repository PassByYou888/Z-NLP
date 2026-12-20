(* ******************************************************************************
  * Z.NLP.Parse - the one unit to put in the uses clause
  *
  * Everything below this unit is a layer: Core is the floor, Atom scans at a
  * position, Pattern compiles a rule, Schema names fields, Table reads tabular
  * text.  A caller that only needs an answer should not have to learn five
  * units, so this unit offers the questions in the shape they are asked:
  *
  *   if NLP_Take_Amount_(Line, V) then           // the amount in this line
  *     Use(V.Number, V.Unit_);
  *   N := NLP_Take_All_(Text, atPhone, Phones);  // every phone number
  *   if NLP_Take_Table_(Paste, T) then ...       // the table in this paste
  *
  *   P := TNLP_Parser.Create_;
  *   P.Add_('order_no', '订单(?<order_no>%order)');
  *   P.Add_('amount',   '金额(?<amount>%amount)');
  *   P.Parse_(Line, Rec);                        // one record
  *   P.Table_To_Records_(T, Rows);               // a table into records
  *   P.To_CSV_(Rows);                            // back out to a file
  *
  * ===========================================================================
  * The one rule worth remembering
  * ===========================================================================
  *   A question is answered about a text, never about "the document".  If the
  *   text holds three amounts, NLP_Take_Amount_ gives the first and
  *   NLP_Take_All_ gives all three; choosing among them is the caller's
  *   business, because only the caller knows which one is "the" amount.
  ****************************************************************************** *)
unit Z.NLP.Parse;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}

interface

uses SysUtils, Z.Core, Z.PascalStrings, Z.UPascalStrings, Z.ListEngine,
  Z.NLP.Parse.Core, Z.NLP.Parse.Atom, Z.NLP.Parse.Pattern,
  Z.NLP.Parse.Schema, Z.NLP.Parse.Table;

{ -------------------------------------------------------------------------- }
{ One question, one answer                                                    }
{ -------------------------------------------------------------------------- }
// The first Kind in Text.  Depending on the atom this is also the cheapest
// route: no pattern is compiled, the scanner runs straight down the text.
function NLP_Take_(const Text_: USystemString; const Kind: TNLP_AtomKind;
  out V: TNLP_Value): Boolean;
// Every Kind in Text, left to right; Max_Items = 0 means all of them.
function NLP_Take_All_(const Text_: USystemString; const Kind: TNLP_AtomKind;
  out Items: TNLP_ValueArray; const Max_Items: Integer = 0): Integer;

function NLP_Take_Amount_(const Text_: USystemString; out V: TNLP_Value): Boolean;
function NLP_Take_Number_(const Text_: USystemString; out V: TNLP_Value): Boolean;
function NLP_Take_Percent_(const Text_: USystemString; out V: TNLP_Value): Boolean;
function NLP_Take_Quantity_(const Text_: USystemString; out V: TNLP_Value): Boolean;
function NLP_Take_Date_(const Text_: USystemString; out V: TNLP_Value): Boolean;
function NLP_Take_Time_(const Text_: USystemString; out V: TNLP_Value): Boolean;
function NLP_Take_Duration_(const Text_: USystemString; out V: TNLP_Value): Boolean;
function NLP_Take_Range_(const Text_: USystemString; out V: TNLP_Value): Boolean;
function NLP_Take_Phone_(const Text_: USystemString; out V: TNLP_Value): Boolean;
function NLP_Take_ID_(const Text_: USystemString; out V: TNLP_Value): Boolean;
function NLP_Take_Order_(const Text_: USystemString; out V: TNLP_Value): Boolean;
function NLP_Take_Email_(const Text_: USystemString; out V: TNLP_Value): Boolean;
function NLP_Take_Url_(const Text_: USystemString; out V: TNLP_Value): Boolean;

// The table inside Text, whatever shape it arrived in.
function NLP_Take_Table_(const Text_: USystemString; out T: TNLP_Table): Boolean;

// One rule, one text, the value of one capture.  For the case that does not
// deserve a schema: "give me the number after 合计".
function NLP_Take_Field_(const Text_, Pattern_, Field_: USystemString;
  out C: TNLP_Capture): Boolean;

{ -------------------------------------------------------------------------- }
{ A parser: a schema plus the three things a batch job does with it           }
{ -------------------------------------------------------------------------- }
type
  TNLP_Parser = class
  private
    FSchema: TNLP_Schema;
    function Get_Ok: Boolean;
    function Get_Error: USystemString;
  public
    constructor Create_;
    destructor Destroy; override;

    // Fluent, same contract as TNLP_Schema.Add_.
    function Add_(const Name_, Pattern_: USystemString;
      const Required_: Boolean = True;
      const Default_: USystemString = ''): TNLP_Parser;
    function Capture_(const Name_, Cap: USystemString): TNLP_Parser;
    property Schema_: TNLP_Schema read FSchema;

    property Ok_: Boolean read Get_Ok;
    property Error_: USystemString read Get_Error;

    // One text, one record.  True when every required field was found.
    function Parse_(const Text_: USystemString; out Rec: TNLP_Fields): Boolean;
    function Parse_Many_(const Lines: TListPascalString;
      out Rows: TNLP_FieldsArray): Integer;

    // A parsed table into records: a column whose header matches a field name
    // becomes that field, and each cell is run through the field's own rule so
    // that '1,234.50元' arrives as a number and not as a string.  Starting row
    // is after the header when the table has one.
    function Table_To_Records_(const T: TNLP_Table;
      out Rows: TNLP_FieldsArray): Integer;
    function To_CSV_(const Rows: TNLP_FieldsArray): USystemString;
  end;

implementation

function NLP_Take_(const Text_: USystemString; const Kind: TNLP_AtomKind;
  out V: TNLP_Value): Boolean;
var
  Items: TNLP_ValueArray;
begin
  V := Default(TNLP_Value);
  Result := NLP_Find_All_(Text_, Kind, Items, 1) > 0;
  if Result then
      V := Items[0];
end;

function NLP_Take_All_(const Text_: USystemString; const Kind: TNLP_AtomKind;
  out Items: TNLP_ValueArray; const Max_Items: Integer): Integer;
begin
  Result := NLP_Find_All_(Text_, Kind, Items, Max_Items);
end;

function NLP_Take_Amount_(const Text_: USystemString; out V: TNLP_Value): Boolean;
begin
  Result := NLP_Take_(Text_, atAmount, V);
end;

function NLP_Take_Number_(const Text_: USystemString; out V: TNLP_Value): Boolean;
begin
  Result := NLP_Take_(Text_, atNum, V);
end;

function NLP_Take_Percent_(const Text_: USystemString; out V: TNLP_Value): Boolean;
begin
  Result := NLP_Take_(Text_, atPercent, V);
end;

function NLP_Take_Quantity_(const Text_: USystemString; out V: TNLP_Value): Boolean;
begin
  Result := NLP_Take_(Text_, atQuantity, V);
end;

function NLP_Take_Date_(const Text_: USystemString; out V: TNLP_Value): Boolean;
begin
  Result := NLP_Take_(Text_, atDate, V);
end;

function NLP_Take_Time_(const Text_: USystemString; out V: TNLP_Value): Boolean;
begin
  Result := NLP_Take_(Text_, atTime, V);
end;

function NLP_Take_Duration_(const Text_: USystemString; out V: TNLP_Value): Boolean;
begin
  Result := NLP_Take_(Text_, atDuration, V);
end;

function NLP_Take_Range_(const Text_: USystemString; out V: TNLP_Value): Boolean;
begin
  Result := NLP_Take_(Text_, atRange, V);
end;

function NLP_Take_Phone_(const Text_: USystemString; out V: TNLP_Value): Boolean;
begin
  Result := NLP_Take_(Text_, atPhone, V);
end;

function NLP_Take_ID_(const Text_: USystemString; out V: TNLP_Value): Boolean;
begin
  Result := NLP_Take_(Text_, atID, V);
end;

function NLP_Take_Order_(const Text_: USystemString; out V: TNLP_Value): Boolean;
begin
  Result := NLP_Take_(Text_, atOrder, V);
end;

function NLP_Take_Email_(const Text_: USystemString; out V: TNLP_Value): Boolean;
begin
  Result := NLP_Take_(Text_, atEmail, V);
end;

function NLP_Take_Url_(const Text_: USystemString; out V: TNLP_Value): Boolean;
begin
  Result := NLP_Take_(Text_, atUrl, V);
end;

function NLP_Take_Table_(const Text_: USystemString; out T: TNLP_Table): Boolean;
begin
  Result := NLP_Parse_Table_(Text_, T);
end;

function NLP_Take_Field_(const Text_, Pattern_, Field_: USystemString;
  out C: TNLP_Capture): Boolean;
var
  P: TNLP_Pattern;
  M: TNLP_Match;
begin
  Result := False;
  C := Default(TNLP_Capture);
  P := TNLP_Pattern.Create_(Pattern_);
  try
    if not P.Ok_ then
        Exit;
    if not P.Find_(Text_, M) then
        Exit;
    if Field_ = '' then
      begin
        C.Name := '';
        C.Raw := M.Raw;
        C.Norm := M.Raw;
        C.Start_ := M.Start_;
        C.Len_ := M.Len_;
        Exit(True);
      end;
    Result := M.Find_(Field_, C);
  finally
    P.Free;
  end;
end;

{ -------------------------------------------------------------------------- }
{ TNLP_Parser                                                                 }
{ -------------------------------------------------------------------------- }

constructor TNLP_Parser.Create_;
begin
  inherited Create;
  FSchema := TNLP_Schema.Create_;
end;

destructor TNLP_Parser.Destroy;
begin
  FSchema.Free;
  inherited Destroy;
end;

function TNLP_Parser.Get_Ok: Boolean;
begin
  Result := FSchema.Ok_;
end;

function TNLP_Parser.Get_Error: USystemString;
begin
  Result := FSchema.Error_;
end;

function TNLP_Parser.Add_(const Name_, Pattern_: USystemString;
  const Required_: Boolean; const Default_: USystemString): TNLP_Parser;
begin
  FSchema.Add_(Name_, Pattern_, Required_, Default_);
  Result := Self;
end;

function TNLP_Parser.Capture_(const Name_, Cap: USystemString): TNLP_Parser;
begin
  FSchema.Capture_(Name_, Cap);
  Result := Self;
end;

function TNLP_Parser.Parse_(const Text_: USystemString;
  out Rec: TNLP_Fields): Boolean;
begin
  Result := FSchema.Parse_(Text_, Rec);
end;

function TNLP_Parser.Parse_Many_(const Lines: TListPascalString;
  out Rows: TNLP_FieldsArray): Integer;
begin
  Result := FSchema.Parse_Many_(Lines, Rows);
end;

function TNLP_Parser.Table_To_Records_(const T: TNLP_Table;
  out Rows: TNLP_FieldsArray): Integer;
var
  r, f, n, First: Integer;
  Rec: TNLP_Fields;
  Cols: array of Integer;
  C: TNLP_Capture;
  Cell: USystemString;
begin
  SetLength(Rows, 0);
  if T = nil then
      Exit(0);
  SetLength(Cols, FSchema.Count);
  for f := 0 to FSchema.Count - 1 do
      Cols[f] := T.Col_Index_(FSchema.Field_Name_(f));
  if T.Header_ then
      First := 1
  else
      First := 0;
  n := 0;
  for r := First to T.Row_Count - 1 do
    begin
      SetLength(Rec.Names, FSchema.Count);
      SetLength(Rec.Items, FSchema.Count);
      SetLength(Rec.Present, FSchema.Count);
      for f := 0 to FSchema.Count - 1 do
        begin
          Rec.Names[f] := FSchema.Field_Name_(f);
          Rec.Items[f] := Default(TNLP_Capture);
          Rec.Present[f] := False;
          if Cols[f] < 0 then
              Continue;
          Cell := T.Cell_(r, Cols[f]);
          if NLP_Trim_(Cell) = '' then
              Continue;
          // The cell goes through the field's own rule: a column holding
          // '1,234.50元' should arrive as 1234.5, not as text.
          if FSchema.Parse_Value_(FSchema.Field_Name_(f), Cell, C) then
            begin
              Rec.Items[f] := C;
              Rec.Present[f] := True;
            end
          else
            begin
              Rec.Items[f].Name := FSchema.Field_Name_(f);
              Rec.Items[f].Raw := Cell;
              Rec.Items[f].Norm := Cell;
              Rec.Present[f] := True;
            end;
        end;
      SetLength(Rows, n + 1);
      Rows[n] := Rec;
      Inc(n);
    end;
  Result := n;
end;

function TNLP_Parser.To_CSV_(const Rows: TNLP_FieldsArray): USystemString;
begin
  Result := FSchema.To_CSV_(Rows);
end;

end.
