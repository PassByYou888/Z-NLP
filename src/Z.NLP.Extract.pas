unit Z.NLP.Extract;

{
  *  Z.NLP.Extract - structured fields out of free Chinese text              *
  *                                                                           *
  *  Search, keywords, summaries and classification answer "what is this     *
  *  text about".  The everyday support-desk question is narrower: "which     *
  *  phone, which order, how much money, which date, which address does this  *
  *  ticket contain" - because those are the fields somebody has to type into *
  *  the CRM before the ticket can be worked on at all.                       *
  *                                                                           *
  *  This is not a trained NER model: no annotation, no weights, no training. *
  *  It is a rule engine with a small explicit grammar, which is what a       *
  *  support desk can audit.  When a rule is wrong the operator sees the      *
  *  wrong span in the table and can say so; a black box that drops a phone   *
  *  number cannot be argued with.                                            *
  *                                                                           *
  *  Rules                                                                    *
  *    phone   : 11 digits starting with 1, '-' and spaces allowed inside,     *
  *              "+86" tolerated, full width digits folded to ASCII            *
  *    order   : 2..4 letters then 6..14 digits (JD202611270001), or 10..20    *
  *              digits right after 订单号 / 单号 / 订单编号 / 运单号           *
  *    amount  : a number carrying a currency unit (元 块 ¥ ￥ RMB); a bare     *
  *              number is not money, otherwise "3 天" becomes 3 yuan          *
  *    date    : 2026-11-27, 2026/11/27, 2026.11.27, 2026年11月27日, 11月27日   *
  *              normalised to ISO; the month-day form borrows DefaultYear     *
  *    address : a continuous Chinese run that looks like an address:          *
  *              省+市, 市+区/县, or a run ending in 号/室/栋/楼/座/弄/院/厦     *
  *    intent  : the request itself (退款/退货/换货/维修/补发/开票/催发/咨询),   *
  *              a document level label, so Position is 0                      *
  *                                                                           *
  *  Two deliberate choices                                                   *
  *    - every hit keeps Raw (exactly as written) and Position, so a caller    *
  *      can highlight it in the source and a test can prove the span came     *
  *      from the text and not from the rule;                                  *
  *    - Mask_ replaces the digits of phones and order numbers while keeping   *
  *      head and tail visible, because a screenshot of a ticket list is a     *
  *      privacy incident waiting to happen.                                   *
  *                                                                           *
  *  All scanning runs on the UTF-16 code units of a TUPascalString, so        *
  *  Position is a character index, never a byte offset - the byte/character    *
  *  confusion that bit the summary stage cannot happen here.                   *
  *                                                                           *
  *  Chinese literals are written as code points instead of source characters   *
  *  in the comparison helpers: a source literal is compiled with the system    *
  *  code page (CP936 here) while the scanned text is UTF-16, and one mismatch  *
  *  silently disables a whole rule.  Word lists that only ever compare         *
  *  USystemString against USystemString are written literally.                *
}

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}

interface

uses SysUtils, Z.Core, Z.PascalStrings, Z.UPascalStrings;

type
  TNLP_EntityKind = (ekPhone, ekOrder, ekAmount, ekDate, ekAddress, ekIntent);
  TNLP_EntityKindSet = set of TNLP_EntityKind;

  TNLP_Entity = record
    Kind: TNLP_EntityKind;
    Raw: USystemString;      // the span exactly as written in the source
    Norm: USystemString;     // normalised value (ISO date, digits, label)
    Position: Integer;       // 1 based character index; 0 for document labels
    Length_: Integer;        // characters covered by the span
    Confidence: Double;      // 1.0 for an exact shape, lower when looser
  end;
  TNLP_EntityArray = array of TNLP_Entity;

  TNLP_Extractor = class(TCore_Object_Intermediate)
  private
    FDefaultYear: Integer;
    FMinAddressChars: Integer;
    FOrderLabels: array [0..4] of USystemString;
    FIntentLabels: array [0..8] of USystemString;
    FAddressLabels: array [0..6] of USystemString;
    FIntentWords: array [0..7] of USystemString;
    procedure InitTables_;
    procedure ScanPhones_(const S: USystemString; var Items: TNLP_EntityArray);
    procedure ScanOrders_(const S: USystemString; var Items: TNLP_EntityArray);
    procedure ScanAmounts_(const S: USystemString; var Items: TNLP_EntityArray);
    procedure ScanDates_(const S: USystemString; var Items: TNLP_EntityArray);
    procedure ScanAddresses_(const S: USystemString; var Items: TNLP_EntityArray);
    procedure DetectIntent_(const S: USystemString; var Items: TNLP_EntityArray);
  public
    constructor Create;
    destructor Destroy; override;

    // Every field of Text_, ordered by position.  Returns the number of hits.
    function Extract_(const Text_: TUPascalString; out Items: TNLP_EntityArray): Integer;
    // Only the requested kinds, ordered by position.
    function ExtractKinds_(const Text_: TUPascalString;
      const Kinds: TNLP_EntityKindSet; out Items: TNLP_EntityArray): Integer;

    // The text with phone and order digits starred out, head and tail kept.
    // Document labels have no span and are never touched.
    function Mask_(const Text_: TUPascalString; const Items: TNLP_EntityArray): TUPascalString;

    property DefaultYear: Integer read FDefaultYear write FDefaultYear;
    property MinAddressChars: Integer read FMinAddressChars write FMinAddressChars;
  end;

// Chinese name of a kind, for reports and CSV headers.
function NLP_EntityKindName_(const Kind: TNLP_EntityKind): USystemString;
// Strongest (first) hit of a kind; False when the kind is absent.
function NLP_FindEntity_(const Items: TNLP_EntityArray; const Kind: TNLP_EntityKind;
  out Entity: TNLP_Entity): Boolean;
// Number of hits of a kind.
function NLP_CountEntity_(const Items: TNLP_EntityArray; const Kind: TNLP_EntityKind): Integer;
// Classify the request of a text without building the full entity list.
function NLP_IntentOf_(const Text_: TUPascalString): USystemString;

implementation

const
  // Code points used by the rules.  Written as numbers so the comparison never
  // depends on the code page the compiler used for the source file.
  CP_YUAN = $5143;      // 元
  CP_KUAI = $5757;      // 块
  CP_YEN_FULL = $FFE5;  // ￥
  CP_YEN_HALF = $00A5;  // ¥
  CP_SHENG = $7701;     // 省
  CP_SHI = $5E02;       // 市
  CP_QU = $533A;        // 区
  CP_XIAN = $53BF;      // 县
  CP_LU = $8DEF;        // 路
  CP_JIE = $8857;       // 街
  CP_DAO = $9053;       // 道
  CP_XIANG = $5DF7;     // 巷
  CP_NIAN = $5E74;      // 年
  CP_YUE = $6708;       // 月
  CP_RI = $65E5;        // 日
  CP_HAO = $53F7;       // 号
  CP_SHI_ROOM = $5BA4;  // 室
  CP_DONG = $680B;      // 栋
  CP_LOU = $697C;       // 楼
  CP_ZUO = $5EA7;       // 座
  CP_NONG = $5F04;      // 弄
  CP_YUAN_UNIT = $9662; // 院
  CP_SHA = $53A6;       // 厦
  CP_YUAN_MONEY = $5143; // 元 (alias used for the 单元 tail)

  // The label tables are built in InitTables_ from code points, not written as
  // source literals: FPC compiles a UTF-8 literal inside a unit through the
  // system code page, so '手机号' arrived here as replacement characters while
  // the same literal in the test program arrived intact.  Building every
  // Chinese string from $XXXX removes the dependency on how the source file's
  // encoding is guessed, in both compilers.

function ChE_(const C: USystemChar; const Code: Integer): Boolean; inline;
begin
  Result := Ord(C) = Code;
end;

function IsAsciiDigit_(const C: USystemChar): Boolean; inline;
var
  v: Integer;
begin
  v := Ord(C);
  Result := (v >= 48) and (v <= 57);
end;

function IsFullWidthDigit_(const C: USystemChar): Boolean; inline;
var
  v: Integer;
begin
  v := Ord(C);
  Result := (v >= 65296) and (v <= 65305);
end;

function IsDigitW_(const C: USystemChar): Boolean; inline;
begin
  Result := IsAsciiDigit_(C) or IsFullWidthDigit_(C);
end;

function DigitCh_(const C: USystemChar): USystemChar; inline;
var
  v: Integer;
begin
  v := Ord(C);
  if (v >= 65296) and (v <= 65305) then
      Result := USystemChar(48 + (v - 65296))
  else
      Result := C;
end;

function IsLetterW_(const C: USystemChar): Boolean; inline;
var
  v: Integer;
begin
  v := Ord(C);
  Result := ((v >= 97) and (v <= 122)) or ((v >= 65) and (v <= 90));
end;

// Chinese ideographs including extension A; punctuation is excluded on purpose,
// because the comma in "1700号，请尽快" must end an address run.
function IsHanW_(const C: USystemChar): Boolean; inline;
var
  v: Integer;
begin
  v := Ord(C);
  Result := ((v >= $4E00) and (v <= $9FFF)) or ((v >= $3400) and (v <= $4DBF));
end;

// Separators a human writes inside a phone number.  A set of USystemChar is
// impossible (sets stop at 256 elements), so this is a function.
function IsPhoneSepW_(const C: USystemChar): Boolean; inline;
var
  v: Integer;
begin
  v := Ord(C);
  Result := (v = 32) or (v = 9) or (v = 45) or (v = $2014) or (v = $00A0) or (v = $3000);
end;

function HasCharW_(const S: USystemString; const Code: Integer): Boolean;
var
  i: Integer;
begin
  Result := False;
  for i := 1 to Length(S) do
      if Ord(S[i]) = Code then
          Exit(True);
end;

function CountDigits_(const S: USystemString; const From_, To_: Integer): Integer;
var
  i: Integer;
begin
  Result := 0;
  for i := From_ to To_ do
      if IsDigitW_(S[i]) then
          Inc(Result);
end;

function LastCharCode_(const S: USystemString): Integer;
begin
  if Length(S) = 0 then
      Result := 0
  else
      Result := Ord(S[Length(S)]);
end;

function UW_(const Codes: array of Integer): USystemString;
var
  i: Integer;
begin
  Result := '';
  for i := 0 to High(Codes) do
      Result := Result + USystemChar(Codes[i]);
end;

function KindLabel_(const Kind: TNLP_EntityKind): USystemString;
begin
  case Kind of
    ekPhone: Result := UW_([$624B, $673A, $53F7]);                     // 手机号
    ekOrder: Result := UW_([$8BA2, $5355, $53F7]);                     // 订单号
    ekAmount: Result := UW_([$91D1, $9899]);                           // 金额
    ekDate: Result := UW_([$65E5, $671F]);                             // 日期
    ekAddress: Result := UW_([$5730, $5740]);                          // 地址
    ekIntent: Result := UW_([$8BC9, $6C42]);                           // 诉求
  else
    Result := UW_([$672A, $77E5]);                                     // 未知
  end;
end;

function NLP_EntityKindName_(const Kind: TNLP_EntityKind): USystemString;
begin
  Result := KindLabel_(Kind);
end;

function NLP_CountEntity_(const Items: TNLP_EntityArray; const Kind: TNLP_EntityKind): Integer;
var
  i: Integer;
begin
  Result := 0;
  for i := 0 to High(Items) do
      if Items[i].Kind = Kind then
          Inc(Result);
end;

function NLP_FindEntity_(const Items: TNLP_EntityArray; const Kind: TNLP_EntityKind;
  out Entity: TNLP_Entity): Boolean;
var
  i: Integer;
begin
  Result := False;
  Entity.Kind := Kind;
  Entity.Raw := '';
  Entity.Norm := '';
  Entity.Position := 0;
  Entity.Length_ := 0;
  Entity.Confidence := 0;
  for i := 0 to High(Items) do
      if Items[i].Kind = Kind then
        begin
          Entity := Items[i];
          Exit(True);
        end;
end;

constructor TNLP_Extractor.Create;
begin
  inherited Create;
  // A "11月27日" date has no year.  The desk sets the year its tickets belong
  // to instead of reading the machine clock, whose answer would change on
  // new year's day without anybody noticing.
  FDefaultYear := 2026;
  FMinAddressChars := 6;
  InitTables_;
end;

procedure TNLP_Extractor.InitTables_;
begin
  // Write these down from code points for the reason given above the const
  // section: the labels must read the same in both compilers regardless of how
  // a Chinese literal in a unit gets decoded.
  FOrderLabels[0] := UW_([$8BA2, $5355, $7F16, $53F7]);   // 订单编号
  FOrderLabels[1] := UW_([$8BA2, $5355, $53F7]);          // 订单号
  FOrderLabels[2] := UW_([$8FD0, $5355, $53F7]);          // 运单号
  FOrderLabels[3] := UW_([$5355, $53F7]);                 // 单号
  // 订单 alone is what most buyers write ("订单2026..."), so it is the last
  // label tried: when two labels fit at the same place the longer one wins.
  FOrderLabels[4] := UW_([$8BA2, $5355]);                 // 订单

  // Each word is exactly two characters, so the scanner steps through the list
  // two at a time.  Order is precedence: 退货退款 is filed as 退款.
  FIntentLabels[0] := UW_([$9000, $6B3E]);  // 退款
  FIntentWords[0] := UW_([$9000, $6B3E, $9000, $94B1, $9000, $8D39, $9000, $5DEE]);
  FIntentLabels[1] := UW_([$9000, $8D27]);  // 退货
  FIntentWords[1] := UW_([$9000, $8D27, $9000, $56DE, $9000, $6389, $5BC4, $56DE]);
  FIntentLabels[2] := UW_([$6362, $8D27]);  // 换货
  FIntentWords[2] := UW_([$6362, $8D27, $66F4, $6362, $6362, $65B0, $6362, $4E00]);
  FIntentLabels[3] := UW_([$7EF4, $4FEE]);  // 维修
  FIntentWords[3] := UW_([$7EF4, $4FEE, $4FEE, $7406, $4FDD, $4FEE, $6545, $969C,
    $635F, $574F, $574F, $4E86, $5931, $7075]);
  FIntentLabels[4] := UW_([$8865, $53D1]);  // 补发
  FIntentWords[4] := UW_([$8865, $53D1, $6F0F, $53D1, $5C11, $53D1, $7F3A, $4EF6, $6F0F, $5BC4]);
  FIntentLabels[5] := UW_([$5F00, $7968]);  // 开票
  FIntentWords[5] := UW_([$53D1, $7968, $5F00, $7968, $62AC, $5934, $7A0E, $53F7]);
  FIntentLabels[6] := UW_([$50AC, $53D1]);  // 催发
  FIntentWords[6] := UW_([$50AC, $53D1, $6CA1, $53D1, $672A, $53D1, $591A, $4E45,
    $51E0, $5929, $5230, $54EA]);
  FIntentLabels[7] := UW_([$54A8, $8BE2]);  // 咨询
  FIntentWords[7] := UW_([$8BF7, $95EE, $80FD, $5426, $53EF, $4EE5, $662F, $5426,
    $600E, $4E48, $67E5, $4E00]);
  FIntentLabels[8] := UW_([$5176, $4ED6]);  // 其他

  // A label in front of the address is not part of the address.  A ticket run
  // reads "收货地址四川省成都市…", so the longest label is stripped first and
  // what remains must still be long enough to be an address.
  FAddressLabels[0] := UW_([$6536, $8D27, $5730, $5740]);  // 收货地址
  FAddressLabels[1] := UW_([$8054, $7CFB, $5730, $5740]);  // 联系地址
  FAddressLabels[2] := UW_([$90AE, $5BC4, $5730, $5740]);  // 邮寄地址
  FAddressLabels[3] := UW_([$8BE6, $7EC6, $5730, $5740]);  // 详细地址
  FAddressLabels[4] := UW_([$5730, $5740, $662F]);         // 地址是
  FAddressLabels[5] := UW_([$5730, $5740]);                // 地址
  FAddressLabels[6] := UW_([$5BC4, $5230]);                // 寄到
end;

destructor TNLP_Extractor.Destroy;
begin
  inherited Destroy;
end;

procedure TNLP_Extractor.ScanPhones_(const S: USystemString; var Items: TNLP_EntityArray);
var
  i, j, n, digits: Integer;
  buf: USystemString;
  accept, localized: Boolean;
  raw: USystemString;
begin
  n := Length(S);
  i := 1;
  while i <= n do
    begin
      if not IsDigitW_(S[i]) then
        begin
          Inc(i);
          continue;
        end;
      // Collect a digit run.  A separator is swallowed only when a digit follows
      // it, so "138-1234-5678" joins while "2026 - 11" stays two numbers.
      buf := '';
      digits := 0;
      j := i;
      while j <= n do
        begin
          if IsDigitW_(S[j]) then
            begin
              buf := buf + DigitCh_(S[j]);
              Inc(digits);
              Inc(j);
            end
          else if (digits > 0) and IsPhoneSepW_(S[j]) and (j + 1 <= n) and
            IsDigitW_(S[j + 1]) and (digits < 13) then
              Inc(j)
          else
              Break;
        end;
      accept := False;
      localized := False;
      if digits = 11 then
          accept := Ord(buf[1]) = Ord('1')
      else if (digits = 13) and (Copy(buf, 1, 3) = '861') then
        begin
          accept := True;
          localized := True;
        end;
      if accept then
        begin
          raw := Copy(S, i, j - i);
          SetLength(Items, Length(Items) + 1);
          Items[High(Items)].Kind := ekPhone;
          Items[High(Items)].Raw := raw;
          if localized then
              Items[High(Items)].Norm := Copy(buf, 3, Length(buf))
          else
              Items[High(Items)].Norm := buf;
          Items[High(Items)].Position := i;
          Items[High(Items)].Length_ := j - i;
          Items[High(Items)].Confidence := 1.0;
        end;
      i := j;
    end;
end;

procedure TNLP_Extractor.ScanOrders_(const S: USystemString; var Items: TNLP_EntityArray);
var
  i, j, k, p, n, letters, digits, at: Integer;
  lab: USystemString;
  found, overlaps: Boolean;
begin
  n := Length(S);
  // Pass 1: letters followed by digits, the shape couriers print.
  i := 1;
  while i <= n do
    begin
      if IsLetterW_(S[i]) and ((i = 1) or not IsLetterW_(S[i - 1])) then
        begin
          j := i;
          letters := 0;
          while (j <= n) and IsLetterW_(S[j]) do
            begin
              Inc(letters);
              Inc(j);
            end;
          k := j;
          digits := 0;
          while (k <= n) and IsDigitW_(S[k]) do
            begin
              Inc(digits);
              Inc(k);
            end;
          if (letters >= 2) and (letters <= 4) and (digits >= 6) and (digits <= 14) then
            begin
              SetLength(Items, Length(Items) + 1);
              Items[High(Items)].Kind := ekOrder;
              Items[High(Items)].Raw := Copy(S, i, k - i);
              Items[High(Items)].Norm := UpperCase(string(Copy(S, i, k - i)));
              Items[High(Items)].Position := i;
              Items[High(Items)].Length_ := k - i;
              Items[High(Items)].Confidence := 0.95;
              i := k;
              continue;
            end;
          i := j;
          continue;
        end;
      Inc(i);
    end;

  // Pass 2: a label followed by a pure digit run.  Up to eight characters may
  // sit between the label and the number ("订单号：NO 2026...").
  for at := 0 to High(FOrderLabels) do
    begin
      lab := FOrderLabels[at];
      i := 1;
      while i <= n do
        begin
          if Copy(S, i, Length(lab)) <> lab then
            begin
              Inc(i);
              continue;
            end;
          j := i + Length(lab);
          found := False;
          while (j <= n) and (j - (i + Length(lab)) <= 8) do
            begin
              if IsDigitW_(S[j]) then
                begin
                  found := True;
                  Break;
                end;
              Inc(j);
            end;
          if not found then
            begin
              Inc(i, Length(lab));
              continue;
            end;
          k := j;
          while (k <= n) and IsDigitW_(S[k]) do
              Inc(k);
          digits := k - j;
          // "单号" is a substring of "订单号", so the same number would be
          // added twice, fourteen characters once for each label.  A span that
          // overlaps an order already collected is the same order.
          overlaps := False;
          for p := 0 to High(Items) do
            if (Items[p].Kind = ekOrder) and
              (j < Items[p].Position + Items[p].Length_) and
              (Items[p].Position < j + digits) then
                overlaps := True;
          if (digits >= 10) and (digits <= 20) and not overlaps then
            begin
              SetLength(Items, Length(Items) + 1);
              Items[High(Items)].Kind := ekOrder;
              Items[High(Items)].Raw := Copy(S, j, k - j);
              Items[High(Items)].Norm := Copy(S, j, k - j);
              Items[High(Items)].Position := j;
              Items[High(Items)].Length_ := k - j;
              Items[High(Items)].Confidence := 0.90;
              i := k;
            end
          else
              Inc(i, Length(lab));
        end;
    end;
end;

procedure TNLP_Extractor.ScanAmounts_(const S: USystemString; var Items: TNLP_EntityArray);
var
  i, j, n, frac: Integer;
  num: USystemString;
  hasUnit, unitAfter, unitBefore: Boolean;
  value: Double;
begin
  n := Length(S);
  i := 1;
  while i <= n do
    begin
      if not IsDigitW_(S[i]) then
        begin
          Inc(i);
          continue;
        end;
      j := i;
      num := '';
      while (j <= n) and IsDigitW_(S[j]) do
        begin
          num := num + DigitCh_(S[j]);
          Inc(j);
        end;
      frac := 0;
      if (j <= n) and (Ord(S[j]) = 46) and (j + 1 <= n) and IsDigitW_(S[j + 1]) then
        begin
          num := num + '.';
          Inc(j);
          while (j <= n) and IsDigitW_(S[j]) and (frac < 2) do
            begin
              num := num + DigitCh_(S[j]);
              Inc(frac);
              Inc(j);
            end;
        end;
      unitAfter := (j <= n) and (ChE_(S[j], CP_YUAN) or ChE_(S[j], CP_KUAI));
      unitBefore := (i > 1) and (ChE_(S[i - 1], CP_YEN_FULL) or ChE_(S[i - 1], CP_YEN_HALF));
      hasUnit := unitAfter or unitBefore;
      if not hasUnit then
          hasUnit := (j + 2 <= n) and (Copy(S, j, 3) = 'RMB');
      if hasUnit and (Length(num) > 0) then
        begin
          value := StrToFloatDef(string(num), 0);
          SetLength(Items, Length(Items) + 1);
          Items[High(Items)].Kind := ekAmount;
          // Raw includes the unit symbol, and Length_ covers exactly what Raw
          // covers: a span that is one character shorter than its own text
          // breaks every highlighter downstream.
          if unitBefore then
            begin
              Items[High(Items)].Raw := Copy(S, i - 1, j - i + 1);
              Items[High(Items)].Position := i - 1;
              Items[High(Items)].Length_ := j - i + 1;
            end
          else if unitAfter then
            begin
              Items[High(Items)].Raw := Copy(S, i, j - i + 1);
              Items[High(Items)].Position := i;
              Items[High(Items)].Length_ := j - i + 1;
            end
          else
            begin
              Items[High(Items)].Raw := Copy(S, i, j - i);
              Items[High(Items)].Position := i;
              Items[High(Items)].Length_ := j - i;
            end;
          Items[High(Items)].Norm := Format('%.2f', [value]);
          Items[High(Items)].Confidence := 0.95;
        end;
      // Never rewind: the next scan starts at the first character that is not
      // part of this number, which also keeps "1299.00元" from being read twice.
      i := j;
    end;
end;

procedure TNLP_Extractor.ScanDates_(const S: USystemString; var Items: TNLP_EntityArray);
var
  i, j, n, y, m, d, got: Integer;
  digitsCount: Integer;
  digitsBuf: USystemString;
  ok: Boolean;
  conf: Double;
  sepOK: Boolean;

  function TakeNum_(var P: Integer; const MaxDigits: Integer; out Value_: Integer): Boolean;
  var
    cnt: Integer;
  begin
    Result := False;
    Value_ := 0;
    cnt := 0;
    while (P <= n) and IsDigitW_(S[P]) and (cnt < MaxDigits) do
      begin
        Value_ := Value_ * 10 + (Ord(DigitCh_(S[P])) - 48);
        Inc(P);
        Inc(cnt);
      end;
    Result := cnt > 0;
  end;

  function IsDateSep_(const C: USystemChar): Boolean;
  begin
    Result := (Ord(C) = 45) or (Ord(C) = 47) or (Ord(C) = 46) or
      ChE_(C, CP_NIAN) or ChE_(C, CP_YUE);
  end;

begin
  n := Length(S);
  i := 1;
  while i <= n do
    begin
      if not IsDigitW_(S[i]) then
        begin
          Inc(i);
          continue;
        end;
      ok := False;
      conf := 1.0;
      y := 0;
      m := 0;
      d := 0;
      j := i;
      digitsCount := 0;
      digitsBuf := '';
      while (j <= n) and IsDigitW_(S[j]) and (digitsCount < 4) do
        begin
          digitsBuf := digitsBuf + DigitCh_(S[j]);
          Inc(j);
          Inc(digitsCount);
        end;
      if (digitsCount = 4) and (j <= n) and IsDateSep_(S[j]) and
        (ChE_(S[j], CP_NIAN) or (Ord(S[j]) in [45, 47, 46])) then
        begin
          y := StrToIntDef(string(digitsBuf), 0);
          Inc(j);
          if TakeNum_(j, 2, m) and (j <= n) and IsDateSep_(S[j]) then
            begin
              Inc(j);
              if TakeNum_(j, 2, d) then
                begin
                  if (j <= n) and ChE_(S[j], CP_RI) then
                      Inc(j);
                  ok := True;
                end;
            end;
        end
      else
        begin
          // Month-day form: 11月27日.  Require both the 月 and the 日 so a
          // "11月" alone does not become a date with a made up day.
          j := i;
          if TakeNum_(j, 2, m) and (j <= n) and ChE_(S[j], CP_YUE) then
            begin
              Inc(j);
              if TakeNum_(j, 2, d) and (j <= n) and ChE_(S[j], CP_RI) then
                begin
                  Inc(j);
                  y := FDefaultYear;
                  ok := True;
                  conf := 0.90;
                end;
            end;
        end;
      if ok then
          if (m < 1) or (m > 12) or (d < 1) or (d > 31) or (y < 1900) or (y > 2200) then
              ok := False;
      if ok then
        begin
          SetLength(Items, Length(Items) + 1);
          Items[High(Items)].Kind := ekDate;
          Items[High(Items)].Raw := Copy(S, i, j - i);
          Items[High(Items)].Norm := Format('%.4d-%.2d-%.2d', [y, m, d]);
          Items[High(Items)].Position := i;
          Items[High(Items)].Length_ := j - i;
          Items[High(Items)].Confidence := conf;
          i := j;
        end
      else
        begin
          // A four digit year that turned out not to be a date must not swallow
          // the characters after it, so resume right behind the digits read.
          if j <= n then
              i := j
          else
              i := n + 1;
        end;
    end;
end;

procedure TNLP_Extractor.ScanAddresses_(const S: USystemString; var Items: TNLP_EntityArray);
var
  i, j, k, n, runStart, runLen: Integer;
  run, lab: USystemString;
  hasSheng, hasShi, hasQuXian, tailOK, accept: Boolean;
  conf: Double;
  tailCode: Integer;
begin
  n := Length(S);
  i := 1;
  while i <= n do
    begin
      if not (IsHanW_(S[i]) or IsDigitW_(S[i])) then
        begin
          Inc(i);
          continue;
        end;
      runStart := i;
      j := i;
      while (j <= n) and (IsHanW_(S[j]) or IsDigitW_(S[j])) do
          Inc(j);
      runLen := j - runStart;
      run := Copy(S, runStart, runLen);
      // Strip a label that the writer glued to the address ("收货地址四川省…").
      // Longest first, and only when something address-like remains behind it.
      for k := 0 to High(FAddressLabels) do
        begin
          lab := FAddressLabels[k];
          if (Length(lab) > 0) and (Length(run) > Length(lab)) and
            (Copy(run, 1, Length(lab)) = lab) then
            begin
              run := Copy(run, Length(lab) + 1, Length(run) - Length(lab));
              runStart := runStart + Length(lab);
              runLen := Length(run);
              Break;
            end;
        end;
      if (runLen >= FMinAddressChars) and (runLen <= 40) then
        begin
          hasSheng := HasCharW_(run, CP_SHENG);
          hasShi := HasCharW_(run, CP_SHI);
          hasQuXian := HasCharW_(run, CP_QU) or HasCharW_(run, CP_XIAN);
          tailCode := LastCharCode_(run);
          // The tail is what separates an address from a district named in a
          // complaint: "武侯区" alone is three characters and never matches.
          tailOK := (tailCode = CP_HAO) or (tailCode = CP_SHI_ROOM) or
            (tailCode = CP_DONG) or (tailCode = CP_LOU) or (tailCode = CP_ZUO) or
            (tailCode = CP_NONG) or (tailCode = CP_YUAN_UNIT) or (tailCode = CP_SHA);
          accept := False;
          conf := 0.0;
          if hasSheng and hasShi then
            begin
              accept := True;
              conf := 0.95;
            end
          else if hasShi and hasQuXian then
            begin
              accept := True;
              conf := 0.90;
            end
          else if tailOK and (hasShi or hasQuXian or HasCharW_(run, CP_LU) or
            HasCharW_(run, CP_JIE) or HasCharW_(run, CP_DAO) or HasCharW_(run, CP_XIANG)) then
            begin
              accept := True;
              conf := 0.85;
            end;
          if accept then
            begin
              SetLength(Items, Length(Items) + 1);
              Items[High(Items)].Kind := ekAddress;
              Items[High(Items)].Raw := run;
              Items[High(Items)].Norm := run;
              Items[High(Items)].Position := runStart;
              Items[High(Items)].Length_ := runLen;
              Items[High(Items)].Confidence := conf;
            end;
        end;
      i := j;
    end;
end;

procedure TNLP_Extractor.DetectIntent_(const S: USystemString; var Items: TNLP_EntityArray);
var
  at, i, p: Integer;
  lab, hit: USystemString;
  chunk: USystemString;
begin
  lab := '';
  hit := '';
  for at := 0 to High(FIntentWords) do
    begin
      p := 1;
      while (p + 1 <= Length(FIntentWords[at])) do
        begin
          chunk := Copy(FIntentWords[at], p, 2);
          i := 1;
          while i + 1 <= Length(S) do
            begin
              if Copy(S, i, 2) = chunk then
                begin
                  lab := FIntentLabels[at];
                  hit := chunk;
                  Break;
                end;
              Inc(i);
            end;
          if lab <> '' then
              Break;
          Inc(p, 2);
        end;
      if lab <> '' then
          Break;
    end;
  if lab = '' then
    begin
      lab := FIntentLabels[8];
      hit := '';
    end;
  SetLength(Items, Length(Items) + 1);
  Items[High(Items)].Kind := ekIntent;
  Items[High(Items)].Raw := hit;
  Items[High(Items)].Norm := lab;
  Items[High(Items)].Position := 0;
  Items[High(Items)].Length_ := 0;
  Items[High(Items)].Confidence := 0.80;
end;

procedure SortEntities_(var Items: TNLP_EntityArray);
var
  i, j: Integer;
  tmp: TNLP_Entity;
begin
  // Insertion sort by position: a handful of hits per text, and a stable order
  // keeps two fields written at the same position from swapping between runs.
  for i := 1 to High(Items) do
    begin
      tmp := Items[i];
      j := i - 1;
      while (j >= 0) and (Items[j].Position > tmp.Position) do
        begin
          Items[j + 1] := Items[j];
          Dec(j);
        end;
      Items[j + 1] := tmp;
    end;
end;

function TNLP_Extractor.Extract_(const Text_: TUPascalString;
  out Items: TNLP_EntityArray): Integer;
var
  S: USystemString;
begin
  SetLength(Items, 0);
  S := Text_;
  ScanPhones_(S, Items);
  ScanOrders_(S, Items);
  ScanAmounts_(S, Items);
  ScanDates_(S, Items);
  ScanAddresses_(S, Items);
  DetectIntent_(S, Items);
  SortEntities_(Items);
  Result := Length(Items);
end;

function TNLP_Extractor.ExtractKinds_(const Text_: TUPascalString;
  const Kinds: TNLP_EntityKindSet; out Items: TNLP_EntityArray): Integer;
var
  all: TNLP_EntityArray;
  i: Integer;
begin
  SetLength(Items, 0);
  Extract_(Text_, all);
  for i := 0 to High(all) do
      if all[i].Kind in Kinds then
        begin
          SetLength(Items, Length(Items) + 1);
          Items[High(Items)] := all[i];
        end;
  Result := Length(Items);
end;

function TNLP_Extractor.Mask_(const Text_: TUPascalString;
  const Items: TNLP_EntityArray): TUPascalString;
var
  S, out_: USystemString;
  i, k, p, keepHead, keepTail, totalDigits, seen: Integer;
  e: TNLP_Entity;
  doMask: Boolean;
begin
  S := Text_;
  out_ := '';
  i := 1;
  while i <= Length(S) do
    begin
      doMask := False;
      for k := 0 to High(Items) do
        begin
          e := Items[k];
          if not (e.Kind in [ekPhone, ekOrder]) then
              continue;
          if (e.Position <> i) or (e.Length_ <= 0) then
              continue;
          if e.Kind = ekPhone then
            begin
              keepHead := 3;
              keepTail := 4;
            end
          else
            begin
              keepHead := 2;
              keepTail := 2;
            end;
          totalDigits := CountDigits_(S, i, i + e.Length_ - 1);
          seen := 0;
          for p := i to i + e.Length_ - 1 do
            begin
              if IsDigitW_(S[p]) then
                begin
                  Inc(seen);
                  if (seen <= keepHead) or (seen > totalDigits - keepTail) then
                      out_ := out_ + DigitCh_(S[p])
                  else
                      out_ := out_ + '*';
                end
              else
                  out_ := out_ + S[p];
            end;
          i := i + e.Length_;
          doMask := True;
          Break;
        end;
      if not doMask then
        begin
          out_ := out_ + S[i];
          Inc(i);
        end;
    end;
  Result := out_;
end;

function NLP_IntentOf_(const Text_: TUPascalString): USystemString;
var
  ext: TNLP_Extractor;
  items: TNLP_EntityArray;
  e: TNLP_Entity;
begin
  Result := '其他';
  ext := TNLP_Extractor.Create;
  try
    ext.Extract_(Text_, items);
    if NLP_FindEntity_(items, ekIntent, e) then
        Result := e.Norm;
  finally
    DisposeObject(ext);
  end;
end;

end.
