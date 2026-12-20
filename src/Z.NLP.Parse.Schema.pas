(* ******************************************************************************
  * Z.NLP.Parse.Schema - named fields out of a text, one rule per field
  *
  * This is the layer a batch job actually uses.  A pattern answers "where does
  * this shape occur"; a schema answers "give me the ten fields of a work order,
  * and tell me which ones were not in the text".
  *
  *   Sch := TNLP_Schema.Create_;
  *   Sch.Add_('order_no', '订单(?<order_no>%order)');
  *   Sch.Add_('amount',   '金额[:：]\s*(?<amount>%amount)');
  *   Sch.Add_('due',      '%date', False);          // optional
  *   if Sch.Parse_(Line, Rec) then ...
  *   Rec.Get_('amount')      -> '1234.5元'
  *   Rec.Number_('amount')   -> 1234.5
  *
  * ===========================================================================
  * The contract
  * ===========================================================================
  *   - A field is either present or absent.  An absent optional field is not an
  *     empty string: Rec.Has_('due') is False, and a CSV cell is left empty.
  *     The difference matters, because a report that cannot tell "no amount
  *     stated" from "amount is blank" silently averages over holes.
  *   - Parse_ returns True only when every required field was found.  The
  *     record is filled either way, so a caller can log the partial one.
  *   - A rule with a capture named like the field takes that capture's value.
  *     A rule without captures takes the whole match, which is what makes
  *     Add_('amount', '%amount') work and keep Number.
  *   - The first match wins.  Text with several candidates needs a narrower
  *     rule, not a different library: guessing which of three amounts is "the"
  *     amount is a business question.
  ****************************************************************************** *)
unit Z.NLP.Parse.Schema;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}

interface

uses SysUtils, Z.Core, Z.PascalStrings, Z.UPascalStrings, Z.ListEngine,
  Z.NLP.Parse.Core, Z.NLP.Parse.Atom, Z.NLP.Parse.Pattern;

type
  // One parsed record: the field names of the schema and what was found.
  // Names is filled from the schema, so a record read back from CSV has the
  // same field order as the schema that produced it.
  TNLP_Fields = record
    Names: array of USystemString;
    Items: array of TNLP_Capture;
    Present: array of Boolean;

    function Index_Of_(const Name_: USystemString): Integer;
    function Has_(const Name_: USystemString): Boolean;
    // Norm when the rule produced one, otherwise Raw; '' when absent.
    function Get_(const Name_: USystemString): USystemString;
    // Exactly as written in the text; '' when absent.
    function Raw_(const Name_: USystemString): USystemString;
    function Number_(const Name_: USystemString): Double;
    function Unit_(const Name_: USystemString): USystemString;
    function Kind_(const Name_: USystemString): TNLP_ValueKind;
    function Count_: Integer;
    function Name_(const Index: Integer): USystemString;
    // 'order_no=JD1 | amount=1234.5元 | due=-'
    function To_Text_: USystemString;
    // Header row values in schema order, with absent fields as ''.
    function To_CSV_: USystemString;
  end;

  TNLP_FieldsArray = array of TNLP_Fields;

  TNLP_Schema_Field = class
  public
    Name: USystemString;
    Pattern_: USystemString;
    Required_: Boolean;
    Default_: USystemString;
    // The capture whose value this field takes; '' means "the field name".
    Cap_Name: USystemString;
    P: TNLP_Pattern;
    destructor Destroy; override;
  end;

  TNLP_Schema = class
  private
    FList: array of TNLP_Schema_Field;
    FOk: Boolean;
    FError: USystemString;
    FIgnore_Case: Boolean;
    function Get_Count: Integer;
    function Get_Field_Name_(const Index: Integer): USystemString;
    procedure Fill_Field_(const Field_: TNLP_Schema_Field;
      const Text_: USystemString; var Rec: TNLP_Fields; const Index: Integer);
  public
    constructor Create_;
    destructor Destroy; override;

    // Fluent: returns Self so rules can be chained.  A required field that the
    // text does not contain makes Parse_ return False.
    function Add_(const Name_, Pattern_: USystemString;
      const Required_: Boolean = True;
      const Default_: USystemString = ''): TNLP_Schema;
    // Point a field at a capture with a different name.
    function Capture_(const Name_, Cap: USystemString): TNLP_Schema;
    // Run one field's rule over a short text - a table cell, say - instead of a
    // whole record.  The value comes back with its Norm / Number intact.
    function Parse_Value_(const Field_Name_, Text_: USystemString;
      out C: TNLP_Capture): Boolean;

    // True when every rule compiled.  A schema with one bad rule is not
    // usable: half a record is worse than a loud failure.
    property Ok_: Boolean read FOk;
    property Error_: USystemString read FError;
    property Count: Integer read Get_Count;
    function Field_Name_(const Index: Integer): USystemString;
    property Ignore_Case: Boolean read FIgnore_Case write FIgnore_Case;

    // Fill one record.  Returns True when all required fields were found.
    function Parse_(const Text_: USystemString; out Rec: TNLP_Fields): Boolean;
    // One record per line; blank lines are skipped.  Returns the row count.
    function Parse_Many_(const Lines: TListPascalString;
      out Rows: TNLP_FieldsArray): Integer; overload;
    function Parse_Many_(const Texts: array of USystemString;
      out Rows: TNLP_FieldsArray): Integer; overload;

    function Header_: USystemString;
    function To_CSV_(const Rows: TNLP_FieldsArray): USystemString;
  end;

implementation

{ -------------------------------------------------------------------------- }
{ TNLP_Fields                                                                 }
{ -------------------------------------------------------------------------- }

function TNLP_Fields.Index_Of_(const Name_: USystemString): Integer;
var
  i: Integer;
begin
  for i := 0 to High(Names) do
    if Names[i] = Name_ then
        Exit(i);
  Result := -1;
end;

function TNLP_Fields.Has_(const Name_: USystemString): Boolean;
var
  i: Integer;
begin
  i := Index_Of_(Name_);
  Result := (i >= 0) and Present[i];
end;

function TNLP_Fields.Get_(const Name_: USystemString): USystemString;
var
  i: Integer;
begin
  Result := '';
  i := Index_Of_(Name_);
  if (i < 0) or not Present[i] then
      Exit;
  if Items[i].Norm <> '' then
      Result := Items[i].Norm
  else
      Result := Items[i].Raw;
end;

function TNLP_Fields.Raw_(const Name_: USystemString): USystemString;
var
  i: Integer;
begin
  Result := '';
  i := Index_Of_(Name_);
  if (i >= 0) and Present[i] then
      Result := Items[i].Raw;
end;

function TNLP_Fields.Number_(const Name_: USystemString): Double;
var
  i: Integer;
begin
  Result := 0;
  i := Index_Of_(Name_);
  if (i >= 0) and Present[i] then
      Result := Items[i].Number;
end;

function TNLP_Fields.Unit_(const Name_: USystemString): USystemString;
var
  i: Integer;
begin
  Result := '';
  i := Index_Of_(Name_);
  if (i >= 0) and Present[i] then
      Result := Items[i].Unit_;
end;

function TNLP_Fields.Kind_(const Name_: USystemString): TNLP_ValueKind;
var
  i: Integer;
begin
  Result := vkNone;
  i := Index_Of_(Name_);
  if (i >= 0) and Present[i] then
      Result := Items[i].Kind;
end;

function TNLP_Fields.Count_: Integer;
begin
  Result := Length(Names);
end;

function TNLP_Fields.Name_(const Index: Integer): USystemString;
begin
  if (Index >= 0) and (Index <= High(Names)) then
      Result := Names[Index]
  else
      Result := '';
end;

function TNLP_Fields.To_Text_: USystemString;
var
  i: Integer;
begin
  Result := '';
  for i := 0 to High(Names) do
    begin
      if i > 0 then
          Result := Result + ' | ';
      if Present[i] then
          Result := Result + Names[i] + '=' + Get_(Names[i])
      else
          Result := Result + Names[i] + '=-';
    end;
end;

function TNLP_Fields.To_CSV_: USystemString;
var
  i: Integer;
begin
  Result := '';
  for i := 0 to High(Names) do
    begin
      if i > 0 then
          Result := Result + ',';
      Result := Result + NLP_CSV_Cell_(Get_(Names[i]));
    end;
end;

{ -------------------------------------------------------------------------- }
{ TNLP_Schema_Field                                                           }
{ -------------------------------------------------------------------------- }

destructor TNLP_Schema_Field.Destroy;
begin
  if P <> nil then
      P.Free;
  inherited Destroy;
end;

{ -------------------------------------------------------------------------- }
{ TNLP_Schema                                                                 }
{ -------------------------------------------------------------------------- }

constructor TNLP_Schema.Create_;
begin
  inherited Create;
  FOk := True;
  FIgnore_Case := True;
end;

destructor TNLP_Schema.Destroy;
var
  i: Integer;
begin
  for i := 0 to High(FList) do
      FList[i].Free;
  SetLength(FList, 0);
  inherited Destroy;
end;

function TNLP_Schema.Get_Count: Integer;
begin
  Result := Length(FList);
end;

function TNLP_Schema.Get_Field_Name_(const Index: Integer): USystemString;
begin
  if (Index >= 0) and (Index <= High(FList)) then
      Result := FList[Index].Name
  else
      Result := '';
end;

function TNLP_Schema.Field_Name_(const Index: Integer): USystemString;
begin
  Result := Get_Field_Name_(Index);
end;

function TNLP_Schema.Add_(const Name_, Pattern_: USystemString;
  const Required_: Boolean; const Default_: USystemString): TNLP_Schema;
var
  F: TNLP_Schema_Field;
  n: Integer;
  i: Integer;
begin
  Result := Self;
  for i := 0 to High(FList) do
    if FList[i].Name = Name_ then
      begin
        // Two rules for one field is a bug in the caller's table building, and
        // it would silently keep the first one; say so instead.
        if FOk then
          begin
            FOk := False;
            FError := 'duplicate field: ' + Name_;
          end;
        Exit;
      end;
  F := TNLP_Schema_Field.Create;
  F.Name := Name_;
  F.Pattern_ := Pattern_;
  F.Required_ := Required_;
  F.Default_ := Default_;
  F.Cap_Name := Name_;
  F.P := TNLP_Pattern.Create_(Pattern_);
  F.P.Ignore_Case := FIgnore_Case;
  if not F.P.Ok_ then
    begin
      if FOk then
          FError := Name_ + ': ' + F.P.Error_;
      FOk := False;
    end;
  n := Length(FList);
  SetLength(FList, n + 1);
  FList[n] := F;
end;

function TNLP_Schema.Capture_(const Name_, Cap: USystemString): TNLP_Schema;
var
  i: Integer;
begin
  Result := Self;
  for i := 0 to High(FList) do
    if FList[i].Name = Name_ then
      begin
        FList[i].Cap_Name := Cap;
        Exit;
      end;
  FOk := False;
  FError := 'capture on unknown field: ' + Name_;
end;

procedure TNLP_Schema.Fill_Field_(const Field_: TNLP_Schema_Field;
  const Text_: USystemString; var Rec: TNLP_Fields; const Index: Integer);
var  M: TNLP_Match;
  C: TNLP_Capture;
  V: TNLP_Value;
begin
  Rec.Present[Index] := False;
  if (Field_.P = nil) or not Field_.P.Ok_ then
      Exit;
  if not Field_.P.Find_(Text_, M) then
      Exit;

  if M.Find_(Field_.Cap_Name, C) and C.Ok_ then
    begin
      Rec.Items[Index] := C;
      Rec.Present[Index] := True;
      Exit;
    end;

  // No capture with that name: the whole match is the value.  When the rule is
  // a single atom, scan it once more so Number and Unit_ survive; without that
  // an amount field would only ever be text.
  Rec.Items[Index].Name := Field_.Name;
  Rec.Items[Index].Start_ := M.Start_;
  Rec.Items[Index].Len_ := M.Len_;
  Rec.Items[Index].Raw := M.Raw;
  Rec.Items[Index].Norm := M.Raw;
  if Field_.P.Bare_Atom_ <> atAny then
    if NLP_Atom_Scan_(Field_.P.Bare_Atom_, Text_, M.Start_, V) then
      begin
        Rec.Items[Index].Kind := V.Kind;
        Rec.Items[Index].Norm := V.Norm;
        Rec.Items[Index].Number := V.Number;
        Rec.Items[Index].Number2 := V.Number2;
        Rec.Items[Index].Unit_ := V.Unit_;
        Rec.Items[Index].Len_ := V.Len;
      end;
  Rec.Present[Index] := True;
end;

function TNLP_Schema.Parse_(const Text_: USystemString;
  out Rec: TNLP_Fields): Boolean;
var
  i: Integer;
begin
  SetLength(Rec.Names, Length(FList));
  SetLength(Rec.Items, Length(FList));
  SetLength(Rec.Present, Length(FList));
  for i := 0 to High(FList) do
    begin
      Rec.Names[i] := FList[i].Name;
      Rec.Items[i] := Default(TNLP_Capture);
      Rec.Present[i] := False;
    end;
  if not FOk then
      Exit(False);
  Result := True;
  for i := 0 to High(FList) do
    begin
      Fill_Field_(FList[i], Text_, Rec, i);
      if (not Rec.Present[i]) and (FList[i].Default_ <> '') then
        begin
          Rec.Items[i].Name := FList[i].Name;
          Rec.Items[i].Raw := FList[i].Default_;
          Rec.Items[i].Norm := FList[i].Default_;
          Rec.Present[i] := True;
        end;
      if (not Rec.Present[i]) and FList[i].Required_ then
          Result := False;
    end;
end;

function TNLP_Schema.Parse_Value_(const Field_Name_, Text_: USystemString;
  out C: TNLP_Capture): Boolean;
var
  i: Integer;
  Rec: TNLP_Fields;
begin
  C := Default(TNLP_Capture);
  Result := False;
  for i := 0 to High(FList) do
    if FList[i].Name = Field_Name_ then
      begin
        SetLength(Rec.Names, 1);
        SetLength(Rec.Items, 1);
        SetLength(Rec.Present, 1);
        Rec.Names[0] := Field_Name_;
        Rec.Items[0] := Default(TNLP_Capture);
        Rec.Present[0] := False;
        Fill_Field_(FList[i], Text_, Rec, 0);
        if Rec.Present[0] then
          begin
            C := Rec.Items[0];
            Result := True;
          end;
        Exit;
      end;
end;

function TNLP_Schema.Parse_Many_(const Lines: TListPascalString;
  out Rows: TNLP_FieldsArray): Integer;
var
  i, n: Integer;
  R: TNLP_Fields;
  S: USystemString;
begin
  SetLength(Rows, 0);
  n := 0;
  for i := 0 to Lines.Count - 1 do
    begin
      S := Lines[i];
      if NLP_Trim_(S) = '' then
          Continue;
      Parse_(S, R);
      SetLength(Rows, n + 1);
      Rows[n] := R;
      Inc(n);
    end;
  Result := n;
end;

function TNLP_Schema.Parse_Many_(const Texts: array of USystemString;
  out Rows: TNLP_FieldsArray): Integer;
var
  i, n: Integer;
  R: TNLP_Fields;
begin
  SetLength(Rows, 0);
  n := 0;
  for i := 0 to High(Texts) do
    begin
      if NLP_Trim_(Texts[i]) = '' then
          Continue;
      Parse_(Texts[i], R);
      SetLength(Rows, n + 1);
      Rows[n] := R;
      Inc(n);
    end;
  Result := n;
end;

function TNLP_Schema.Header_: USystemString;
var
  i: Integer;
begin
  Result := '';
  for i := 0 to High(FList) do
    begin
      if i > 0 then
          Result := Result + ',';
      Result := Result + NLP_CSV_Cell_(FList[i].Name);
    end;
end;

function TNLP_Schema.To_CSV_(const Rows: TNLP_FieldsArray): USystemString;
var
  i: Integer;
begin
  Result := Header_ + #13#10;
  for i := 0 to High(Rows) do
      Result := Result + Rows[i].To_CSV_ + #13#10;
end;

end.
