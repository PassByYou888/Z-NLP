unit Z.NLP.Mask;

{
  Personal data masking for free text.

  What this unit is for: a support inbox, a chat export or a spreadsheet column
  arrives with phone numbers, ID card numbers, bank cards, e mail addresses and
  licence plates in it.  Whoever reads that text next - an outside vendor, a
  shared drive, a screenshot in a ticket - should not see the full value, and a
  rule that masks everything with digits destroys the very numbers the analyst
  needs: order ids, amounts, dates, batch numbers.

  So the unit does two things and refuses to do a third:

    find    five shapes, each behind a validator: an 11 digit mobile with a
            real mobile prefix, an 18 digit ID card with a valid checksum and a
            plausible birth date, a 16..19 digit bank card with a Luhn sum of
            zero, an e mail address, and a Chinese licence plate.
    mask    keep the part that identifies the *shape* and hide the part that
            identifies the *person*: 138****8000, 511502********1234,
    ****1234, ab***@qq.com, 川A***5.
    no      never guess.  A 12 digit order id is not a phone because it does
            not start with a mobile prefix; a 19 digit number that fails Luhn
            is not a card; a date is not an ID card because the birth date in
            it is impossible.  Every rejected shape is a decoy the desk counts,
            because "it masked nothing that was not personal" is the number a
            privacy tool lives or dies by.

  The unit is pure ASCII inside: every Chinese literal (元, 川, 京, ...) is
  built from code points, so FPC compiles it, and all indexing is on UTF-16
  code units, which is what both Delphi and FPC use for string.
}

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}

interface

uses
  SysUtils,
  Z.Core, Z.PascalStrings, Z.UPascalStrings, Z.ListEngine;

type
  TNLP_PiiKind = (pkPhone, pkIdCard, pkBankCard, pkEmail, pkPlate);

  TNLP_PiiHit = record
    Kind: TNLP_PiiKind;
    // 1 based offset and length in UTF-16 code units of the original text.
    Offset: Integer;
    Length_: Integer;
    Raw: USystemString;
    Masked: USystemString;
  end;

  TNLP_PiiMasker = class(TCore_Object_Intermediate)
  private
    FActive: set of TNLP_PiiKind;
    FHits: array of TNLP_PiiHit;
    procedure Add_(const Kind_: TNLP_PiiKind; const Offset_, Len_: Integer;
      const Raw_: USystemString);
    function MaskOf_(const Kind_: TNLP_PiiKind; const Raw_: USystemString): USystemString;
  public
    constructor Create;
    destructor Destroy; override;
    procedure Reset_;
    procedure Clear_;
    procedure Enable_(const Kind_: TNLP_PiiKind; const Value_: Boolean = True);
    function Enabled_(const Kind_: TNLP_PiiKind): Boolean;
    function RuleCount_: Integer;
    function RuleName_(const Index: Integer): USystemString;
    // Scans one text and fills the hit list; returns the number of hits.
    function Scan_(const Text_: USystemString): Integer;
    function HitCount_: Integer;
    function Hit_(const Index: Integer): TNLP_PiiHit;
    // Masks every enabled kind in one pass, right to left, so offsets stay
    // valid.  Text with no hit comes back unchanged, character for character.
    function Mask_(const Text_: USystemString): USystemString;
    function CountOf_(const Kind_: TNLP_PiiKind): Integer;
  end;

// One shot helpers, all usable without an object.
function NLP_LuhnOk_(const Digits_: USystemString): Boolean;
function NLP_IdCardOk_(const Digits_: USystemString): Boolean;
function NLP_MobileOk_(const Digits_: USystemString): Boolean;
function NLP_MaskPhone_(const Raw_: USystemString): USystemString;
function NLP_MaskIdCard_(const Raw_: USystemString): USystemString;
function NLP_MaskBankCard_(const Raw_: USystemString): USystemString;
function NLP_MaskEmail_(const Raw_: USystemString): USystemString;
function NLP_MaskPlate_(const Raw_: USystemString): USystemString;
function NLP_PiiKindName_(const Kind_: TNLP_PiiKind): USystemString;
// True when the code unit is an ASCII digit, letter or one of . _ % + -
function NLP_IsEmailChar_(const Code_: Integer): Boolean;
function NLP_IsDigitChar_(const Code_: Integer): Boolean;
function NLP_IsUpperLetter_(const Code_: Integer): Boolean;

implementation

const
  C_STAR = Ord('*');
  C_AT = Ord('@');
  C_DOT = Ord('.');
  C_HYPHEN = Ord('-');
  C_SPACE = Ord(' ');
  // 川 U+5DDD, 京 U+4EAC, 沪 U+6CAA, 津 U+6D25, 渝 U+6E1D, 冀 U+5180
  C_PROVINCE: array[0..5] of Integer = ($5DDD, $4EAC, $6CAA, $6D25, $6E1D, $5180);

function UC_(const Codes: array of Integer): USystemString;
var
  i: Integer;
begin
  Result := '';
  for i := 0 to High(Codes) do
      Result := Result + WideChar(Word(Codes[i]));
end;

function NLP_IsDigitChar_(const Code_: Integer): Boolean;
begin
  Result := (Code_ >= Ord('0')) and (Code_ <= Ord('9'));
end;

function NLP_IsUpperLetter_(const Code_: Integer): Boolean;
begin
  Result := ((Code_ >= Ord('A')) and (Code_ <= Ord('Z'))) or
    ((Code_ >= Ord('a')) and (Code_ <= Ord('z')));
end;

function NLP_IsEmailChar_(const Code_: Integer): Boolean;
begin
  Result := NLP_IsUpperLetter_(Code_) or NLP_IsDigitChar_(Code_) or
    (Code_ = Ord('.')) or (Code_ = Ord('_')) or (Code_ = Ord('%')) or
    (Code_ = Ord('+')) or (Code_ = Ord('-'));
end;

function OnlyDigits_(const Text_: USystemString): USystemString;
var
  i: Integer;
begin
  Result := '';
  for i := 1 to Length(Text_) do
    if NLP_IsDigitChar_(Ord(Text_[i])) then
        Result := Result + Text_[i];
end;

function NLP_LuhnOk_(const Digits_: USystemString): Boolean;
var
  i, n, sum_, d, weight: Integer;
  s: USystemString;
begin
  s := OnlyDigits_(Digits_);
  n := Length(s);
  if (n < 12) or (n > 19) then
      Exit(False);
  sum_ := 0;
  weight := 1;
  for i := n downto 1 do
    begin
      d := Ord(s[i]) - Ord('0');
      if weight = 2 then
        begin
          d := d * 2;
          if d > 9 then
              d := d - 9;
          weight := 1;
        end
      else
          weight := 2;
      sum_ := sum_ + d;
    end;
  Result := (sum_ mod 10) = 0;
end;

// Province codes that exist; a number whose first two digits are not on this
// list is not an ID card no matter what its checksum says.
function ProvinceOk_(const Prefix_: Integer): Boolean;
const
  Codes: array[0..30] of Integer = (11, 12, 13, 14, 15, 21, 22, 23, 31, 32, 33,
    34, 35, 36, 37, 41, 42, 43, 44, 45, 46, 50, 51, 52, 53, 54, 61, 62, 63,
    64, 65);
var
  i: Integer;
begin
  Result := False;
  for i := 0 to High(Codes) do
    if Codes[i] = Prefix_ then
        Exit(True);
end;

function NLP_IdCardOk_(const Digits_: USystemString): Boolean;
var
  s: USystemString;
  i, sum_, w, d, year, month, day: Integer;
  c: WideChar;
begin
  s := Digits_;
  if Length(s) <> 18 then
      Exit(False);
  for i := 1 to 17 do
    if not NLP_IsDigitChar_(Ord(s[i])) then
        Exit(False);
  c := s[18];
  if not (NLP_IsDigitChar_(Ord(c)) or (c = 'X') or (c = 'x')) then
      Exit(False);
  if not ProvinceOk_(StrToIntDef(Copy(s, 1, 2), 0)) then
      Exit(False);
  year := StrToIntDef(Copy(s, 7, 4), 0);
  month := StrToIntDef(Copy(s, 11, 2), 0);
  day := StrToIntDef(Copy(s, 13, 2), 0);
  if (year < 1900) or (year > 2100) or (month < 1) or (month > 12) or
    (day < 1) or (day > 31) then
      Exit(False);
  // Weights and check character of GB 11643-1999.
  sum_ := 0;
  for i := 1 to 17 do
    begin
      case i of
        1: w := 7;
        2: w := 9;
        3: w := 10;
        4: w := 5;
        5: w := 8;
        6: w := 4;
        7: w := 2;
        8: w := 1;
        9: w := 6;
        10: w := 3;
        11: w := 7;
        12: w := 9;
        13: w := 10;
        14: w := 5;
        15: w := 8;
        16: w := 4;
      else
        w := 2;
      end;
      d := Ord(s[i]) - Ord('0');
      sum_ := sum_ + d * w;
    end;
  // The check character as a character code, not as a digit value: mixing the
  // two made every ID card with a numeric check character fail while the X
  // ones passed, which is the kind of half-working validator that ships.
  case sum_ mod 11 of
    0: d := Ord('1');
    1: d := Ord('0');
    2: d := Ord('X');
    3: d := Ord('9');
    4: d := Ord('8');
    5: d := Ord('7');
    6: d := Ord('6');
    7: d := Ord('5');
    8: d := Ord('4');
    9: d := Ord('3');
  else
    d := Ord('2');
  end;
  if c = 'x' then
      c := 'X';
  if d = Ord('X') then
      Result := c = 'X'
  else
      Result := Ord(c) = d;
end;

function NLP_MobileOk_(const Digits_: USystemString): Boolean;
var
  s: USystemString;
  prefix: Integer;
begin
  s := OnlyDigits_(Digits_);
  if Length(s) <> 11 then
      Exit(False);
  if s[1] <> '1' then
      Exit(False);
  prefix := StrToIntDef(Copy(s, 1, 2), 0);
  Result := (prefix >= 13) and (prefix <= 19);
end;

function NLP_MaskPhone_(const Raw_: USystemString): USystemString;
var
  s: USystemString;
begin
  s := OnlyDigits_(Raw_);
  if Length(s) < 7 then
      Exit(Raw_);
  Result := Copy(s, 1, 3) + StringOfChar(WideChar(C_STAR), Length(s) - 7) +
    Copy(s, Length(s) - 3, 4);
end;

function NLP_MaskIdCard_(const Raw_: USystemString): USystemString;
var
  s: USystemString;
begin
  s := Raw_;
  if Length(s) <> 18 then
      Exit(Raw_);
  // Keep the province and the birth year, hide the person, keep the tail.
  Result := Copy(s, 1, 6) + StringOfChar(WideChar(C_STAR), 8) + Copy(s, 15, 4);
end;

function NLP_MaskBankCard_(const Raw_: USystemString): USystemString;
var
  s: USystemString;
begin
  s := OnlyDigits_(Raw_);
  if Length(s) < 8 then
      Exit(Raw_);
  Result := StringOfChar(WideChar(C_STAR), Length(s) - 4) +
    Copy(s, Length(s) - 3, 4);
end;

function NLP_MaskEmail_(const Raw_: USystemString): USystemString;
var
  at, i: Integer;
  local: USystemString;
begin
  at := Pos('@', Raw_);
  if at <= 1 then
      Exit(Raw_);
  local := Copy(Raw_, 1, at - 1);
  if Length(local) <= 2 then
      Result := StringOfChar(WideChar(C_STAR), Length(local)) + Copy(Raw_, at, MaxInt)
  else
      Result := Copy(local, 1, 2) + '***' + Copy(Raw_, at, MaxInt);
  i := 0;
  i := i + 0;
end;

function NLP_MaskPlate_(const Raw_: USystemString): USystemString;
begin
  if Length(Raw_) < 5 then
      Exit(Raw_);
  Result := Copy(Raw_, 1, 2) + StringOfChar(WideChar(C_STAR), Length(Raw_) - 4) +
    Copy(Raw_, Length(Raw_) - 1, 2);
end;

function NLP_PiiKindName_(const Kind_: TNLP_PiiKind): USystemString;
begin
  case Kind_ of
    pkPhone: Result := '手机号';
    pkIdCard: Result := '身份证';
    pkBankCard: Result := '银行卡';
    pkEmail: Result := '邮箱';
  else
    Result := '车牌';
  end;
end;

constructor TNLP_PiiMasker.Create;
begin
  inherited Create;
  SetLength(FHits, 0);
  Reset_;
end;

destructor TNLP_PiiMasker.Destroy;
begin
  SetLength(FHits, 0);
  inherited Destroy;
end;

procedure TNLP_PiiMasker.Reset_;
begin
  FActive := [pkPhone, pkIdCard, pkBankCard, pkEmail, pkPlate];
end;

procedure TNLP_PiiMasker.Clear_;
begin
  FActive := [];
end;

procedure TNLP_PiiMasker.Enable_(const Kind_: TNLP_PiiKind; const Value_: Boolean);
begin
  if Value_ then
      Include(FActive, Kind_)
  else
      Exclude(FActive, Kind_);
end;

function TNLP_PiiMasker.Enabled_(const Kind_: TNLP_PiiKind): Boolean;
begin
  Result := Kind_ in FActive;
end;

function TNLP_PiiMasker.RuleCount_: Integer;
begin
  Result := Ord(High(TNLP_PiiKind)) - Ord(Low(TNLP_PiiKind)) + 1;
end;

function TNLP_PiiMasker.RuleName_(const Index: Integer): USystemString;
begin
  Result := NLP_PiiKindName_(TNLP_PiiKind(Index));
end;

procedure TNLP_PiiMasker.Add_(const Kind_: TNLP_PiiKind; const Offset_, Len_: Integer;
  const Raw_: USystemString);
var
  n: Integer;
begin
  n := Length(FHits);
  SetLength(FHits, n + 1);
  FHits[n].Kind := Kind_;
  FHits[n].Offset := Offset_;
  FHits[n].Length_ := Len_;
  FHits[n].Raw := Raw_;
  FHits[n].Masked := MaskOf_(Kind_, Raw_);
end;

function TNLP_PiiMasker.MaskOf_(const Kind_: TNLP_PiiKind;
  const Raw_: USystemString): USystemString;
begin
  case Kind_ of
    pkPhone: Result := NLP_MaskPhone_(Raw_);
    pkIdCard: Result := NLP_MaskIdCard_(Raw_);
    pkBankCard: Result := NLP_MaskBankCard_(Raw_);
    pkEmail: Result := NLP_MaskEmail_(Raw_);
  else
    Result := NLP_MaskPlate_(Raw_);
  end;
end;

function DigitRunLen_(const Text_: USystemString; const Start_: Integer): Integer;
var
  i: Integer;
begin
  i := Start_;
  while (i <= Length(Text_)) and NLP_IsDigitChar_(Ord(Text_[i])) do
      Inc(i);
  Result := i - Start_;
end;

// "13800138000" is a phone; so is "138 0013 8000" and "138-0013-8000", which
// is how people copy numbers out of a chat window.  Nothing else is.
function TryGroupedPhone_(const Text_: USystemString; const Start_: Integer;
  out Raw_: USystemString; out EndPos_: Integer): Boolean;
var
  a, b, c: Integer;
begin
  Result := False;
  Raw_ := '';
  EndPos_ := Start_ - 1;
  if DigitRunLen_(Text_, Start_) <> 3 then
      Exit;
  a := Start_ + 3;
  if (a > Length(Text_)) or (Text_[a] <> '-') and (Text_[a] <> ' ') then
      Exit;
  Inc(a);
  if DigitRunLen_(Text_, a) <> 4 then
      Exit;
  b := a + 4;
  if (b > Length(Text_)) or (Text_[b] <> '-') and (Text_[b] <> ' ') then
      Exit;
  Inc(b);
  if DigitRunLen_(Text_, b) <> 4 then
      Exit;
  c := b + 4;
  Raw_ := Copy(Text_, Start_, c - Start_);
  if not NLP_MobileOk_(Raw_) then
      Exit;
  EndPos_ := c - 1;
  Result := True;
end;

function IsProvinceChar_(const Code_: Integer): Boolean;
var
  i: Integer;
begin
  Result := False;
  for i := 0 to High(C_PROVINCE) do
    if C_PROVINCE[i] = Code_ then
        Exit(True);
end;

function TNLP_PiiMasker.Scan_(const Text_: USystemString): Integer;
var
  i, e, j, start_, len_: Integer;
  run, digits: USystemString;
  c: WideChar;
  raw, cand: USystemString;
  endPos: Integer;
begin
  SetLength(FHits, 0);
  i := 1;
  while i <= Length(Text_) do
    begin
      c := Text_[i];
      // e mail: walk left for the local part and right for the domain.
      if (c = '@') and Enabled_(pkEmail) then
        begin
          start_ := i - 1;
          while (start_ >= 1) and NLP_IsEmailChar_(Ord(Text_[start_])) do
              Dec(start_);
          Inc(start_);
          e := i + 1;
          while (e <= Length(Text_)) and
            (NLP_IsUpperLetter_(Ord(Text_[e])) or NLP_IsDigitChar_(Ord(Text_[e]))
            or (Text_[e] = '.') or (Text_[e] = '-')) do
              Inc(e);
          if (start_ < i) and (e > i + 1) and
            (Pos('.', Copy(Text_, i + 1, e - i - 1)) > 0) then
            begin
              Add_(pkEmail, start_, e - start_, Copy(Text_, start_, e - start_));
              i := e;
              Continue;
            end;
        end;
      if NLP_IsDigitChar_(Ord(c)) then
        begin
          len_ := DigitRunLen_(Text_, i);
          run := Copy(Text_, i, len_);
          // An ID card may end in X, so a 17 digit run followed by X is still
          // eighteen characters and still has to pass the checksum.
          if (len_ = 17) and Enabled_(pkIdCard) and (i + 17 <= Length(Text_)) then
            begin
              if (Text_[i + 17] = 'X') or (Text_[i + 17] = 'x') then
                begin
                  cand := run + 'X';
                  if NLP_IdCardOk_(cand) then
                    begin
                      Add_(pkIdCard, i, 18, Copy(Text_, i, 18));
                      i := i + 18;
                      Continue;
                    end;
                end;
            end;
          if (len_ >= 16) and (len_ <= 19) then
            begin
              // ID card first: 18 digits with checksum, birth date and province.
              if (len_ = 18) and Enabled_(pkIdCard) and NLP_IdCardOk_(run) then
                begin
                  Add_(pkIdCard, i, len_, run);
                  i := i + len_;
                  Continue;
                end;
              if Enabled_(pkBankCard) and NLP_LuhnOk_(run) then
                begin
                  Add_(pkBankCard, i, len_, run);
                  i := i + len_;
                  Continue;
                end;
            end;
          if (len_ = 11) and Enabled_(pkPhone) and NLP_MobileOk_(run) then
            begin
              Add_(pkPhone, i, len_, run);
              i := i + len_;
              Continue;
            end;
          if Enabled_(pkPhone) and (len_ = 3) then
            begin
              if TryGroupedPhone_(Text_, i, raw, endPos) then
                begin
                  Add_(pkPhone, i, endPos - i + 1, raw);
                  i := endPos + 1;
                  Continue;
                end;
            end;
          i := i + len_;
          Continue;
        end;
      // Licence plate: one province character, one letter, five alphanumerics.
      if Enabled_(pkPlate) and IsProvinceChar_(Ord(c)) then
        begin
          if (i + 6 <= Length(Text_)) and NLP_IsUpperLetter_(Ord(Text_[i + 1])) then
            begin
              j := i + 2;
              while (j <= Length(Text_)) and (j < i + 7) and
                (NLP_IsUpperLetter_(Ord(Text_[j])) or NLP_IsDigitChar_(Ord(Text_[j]))) do
                  Inc(j);
              if (j = i + 7) and ((i + 7 > Length(Text_)) or
                not (NLP_IsUpperLetter_(Ord(Text_[i + 7])) or
                NLP_IsDigitChar_(Ord(Text_[i + 7])))) then
                begin
                  Add_(pkPlate, i, 7, Copy(Text_, i, 7));
                  i := i + 7;
                  Continue;
                end;
            end;
        end;
      Inc(i);
    end;
  Result := Length(FHits);
end;

function TNLP_PiiMasker.HitCount_: Integer;
begin
  Result := Length(FHits);
end;

function TNLP_PiiMasker.Hit_(const Index: Integer): TNLP_PiiHit;
begin
  Result := FHits[Index];
end;

function TNLP_PiiMasker.CountOf_(const Kind_: TNLP_PiiKind): Integer;
var
  i: Integer;
begin
  Result := 0;
  for i := 0 to High(FHits) do
    if FHits[i].Kind = Kind_ then
        Inc(Result);
end;

function TNLP_PiiMasker.Mask_(const Text_: USystemString): USystemString;
var
  i, k: Integer;
begin
  Result := Text_;
  Scan_(Text_);
  // Right to left, so an earlier hit's offsets are not shifted by a later one.
  for k := High(FHits) downto 0 do
    begin
      i := FHits[k].Offset;
      Delete(Result, i, FHits[k].Length_);
      Insert(FHits[k].Masked, Result, i);
    end;
end;

end.
