unit _511_MaskCore;

{
  Demo 511 - personal data desk, engine half.  Lazarus/FPC port of
  S:\NLP_Demo\_511_NLP_MaskDesk\_511_MaskCore.pas.

  What it is for: a support inbox, a chat export or a spreadsheet column
  carries phone numbers, ID cards, bank cards, e-mail addresses and licence
  plates.  Whoever reads that text next must not see the full value, and
  whoever analyses it still needs the order ids, the amounts and the dates -
  which is why "mask every number" is not an answer.

  The corpus is 120 documents.  100 carry one to three planted personal values
  (the truth is recorded, so recall has a denominator); 20 are clean and carry
  only decoys.  Every document also carries the same four decoys that have to
  survive: a twelve digit order id, an amount with a thousands separator, a
  date and a batch code.

  Three numbers, deliberately different:
    recall      planted values that are gone from the masked text
    over-mask   spans masked although nothing planted them there
    decoys      decoys still present, character for character

  A masker that hides everything scores 100% recall and 0% on the third
  number, which is exactly why the third number is printed.

  Porting notes:
  * Z.NLP.Mask works in USystemString (UTF-16).  Under FPC an implicit
    AnsiString -> USystemString conversion mistags the bytes, so every call
    goes through WideOf_ / Utf8Of_.  These two functions are unit private and
    are the only place this unit crosses the encoding line.
  * TStringList is used for the CSV only, where it never compares strings.
    Comparison inside an LCL process raises EOSError 6 in FPC 3.2.2 (see
    Q:\Porting_KB\13_nlp_port.md, 510 section), so no lookup table is a
    TStringList.
}

{$MODE DELPHI}{$H+}

interface

uses
  SysUtils, Classes, DateUtils,
  Z.Core, Z.PascalStrings, Z.UPascalStrings,
  Z.NLP.Mask;

const
  DOC_COUNT = 120;
  CLEAN_DOCS = 20;
  DECOY_COUNT = 4;

type
  TPlant = record
    Kind: TNLP_PiiKind;
    Raw: string;
  end;

  TMaskDoc = record
    Index: Integer;
    Text: string;
    Masked: string;
    Plants: array of TPlant;
    DecoyOk: Boolean;
    Decoys: array of string;
    DecoyMasked: Integer;
    OverMasked: Integer;
    GoneCount: Integer;
    DirtyIndex: Integer;   // 1 based position in the dirty subset, or -1
  end;

  TMaskCore = class
  private
    FSeed: Int64;
    FMasker: TNLP_PiiMasker;
    FMs: Integer;
    function NextRand_(const Max_: Integer): Integer;
    function PhoneOf_(const Salt_: Integer): string;
    function IdOf_(const Salt_: Integer): string;
    function CardOf_(const Salt_: Integer): string;
    function EmailOf_(const Salt_: Integer): string;
    function PlateOf_(const Salt_: Integer): string;
  public
    Ready_: Boolean;
    Docs: array of TMaskDoc;
    DocCount_: Integer;
    PlantTotal: Integer;
    GoneTotal: Integer;
    OverTotal: Integer;
    DecoyTotal: Integer;
    DecoyKept: Integer;
    CleanPassed: Integer;
    CleanChanged: Integer;
    Ms: Integer;
    constructor Create;
    destructor Destroy; override;
    procedure Init(out Detail: string);
    procedure GenerateDocs;
    procedure MaskAll;
    function KindCount_(const Kind_: TNLP_PiiKind): Integer;
    function KindGone_(const Kind_: TNLP_PiiKind): Integer;
    function KindName_(const Kind_: TNLP_PiiKind): string;
    function MaskedSample_(const Index: Integer): string;
    function ExpectedMask_(const Kind_: TNLP_PiiKind; const Raw_: string): string;
    function SummaryLine: string;
    function ExportCsv(const FileName: string; out Detail: string): Boolean;
  end;

{ UTF-8 bytes -> UnicodeString and back, retagged so '=' stays bytewise. }
function WideOf_(const S: string): USystemString;
function Utf8Of_(const W: USystemString): string;
{ Length in characters and a character-accurate head, for the list preview. }
function CharCount_(const S: string): Integer;
function Utf8Head_(const S: string; const Chars: Integer): string;

implementation

const
  SURNAMES: array [0 .. 5] of string =
    ('张', '李', '王', '刘', '陈', '赵');

function WideOf_(const S: string): USystemString;
begin
  Result := U_From_P(TPascalString(S));
end;

function Utf8Of_(const W: USystemString): string;
var
  p: TPascalString;
  tmp: string;
  i: Integer;
begin
  p := P_From_U(W);
  SetLength(tmp, p.L);
  for i := 1 to p.L do
      tmp[i] := p.Text[i];
  Result := tmp;
end;

function StepAt_(const S: string; const I: Integer): Integer;
var
  lead: Integer;
begin
  if (I < 1) or (I > Length(S)) then
      Exit(0);
  lead := Ord(S[I]);
  if lead < $80 then
      Result := 1
  else if (lead and $E0) = $C0 then
      Result := 2
  else if (lead and $F0) = $E0 then
      Result := 3
  else if (lead and $F8) = $F0 then
      Result := 4
  else
      Result := 1;
end;

function CharCount_(const S: string): Integer;
var
  i: Integer;
begin
  Result := 0;
  i := 1;
  while i <= Length(S) do
    begin
      Inc(Result);
      i := i + StepAt_(S, i);
    end;
end;

function Utf8Head_(const S: string; const Chars: Integer): string;
var
  i, n: Integer;
begin
  i := 1;
  n := 0;
  while (i <= Length(S)) and (n < Chars) do
    begin
      i := i + StepAt_(S, i);
      Inc(n);
    end;
  Result := Copy(S, 1, i - 1);
end;

function OnlyDigits(const Text_: string): string;
var
  i: Integer;
begin
  Result := '';
  for i := 1 to Length(Text_) do
    if (Text_[i] >= '0') and (Text_[i] <= '9') then
        Result := Result + Text_[i];
end;

// A valid Luhn check digit for the 15 digits given.
function LuhnDigit(const Base_: string): string;
var
  i, n, sum_: Integer;
  dbl: Boolean;
begin
  sum_ := 0;
  dbl := True;
  for i := Length(Base_) downto 1 do
    begin
      n := Ord(Base_[i]) - Ord('0');
      if dbl then
        begin
          n := n * 2;
          if n > 9 then
              n := n - 9;
        end;
      sum_ := sum_ + n;
      dbl := not dbl;
    end;
  Result := IntToStr((10 - (sum_ mod 10)) mod 10);
end;

function IdCheckChar(const First17: string): Char;
const
  W: array [1 .. 17] of Integer =
    (7, 9, 10, 5, 8, 4, 2, 1, 6, 3, 7, 9, 10, 5, 8, 4, 2);
var
  i, sum_: Integer;
begin
  sum_ := 0;
  for i := 1 to 17 do
      sum_ := sum_ + (Ord(First17[i]) - Ord('0')) * W[i];
  case sum_ mod 11 of
    0: Result := '1';
    1: Result := '0';
    2: Result := 'X';
    3: Result := '9';
    4: Result := '8';
    5: Result := '7';
    6: Result := '6';
    7: Result := '5';
    8: Result := '4';
    9: Result := '3';
  else
    Result := '2';
  end;
end;

constructor TMaskCore.Create;
begin
  inherited Create;
  FMasker := TNLP_PiiMasker.Create;
  FSeed := 511;
  Ready_ := False;
  SetLength(Docs, 0);
end;

destructor TMaskCore.Destroy;
begin
  FreeAndNil(FMasker);
  inherited Destroy;
end;

function TMaskCore.NextRand_(const Max_: Integer): Integer;
begin
  FSeed := (FSeed * 1103515245 + 12345) mod 2147483648;
  if Max_ <= 0 then
      Exit(0);
  Result := (FSeed shr 8) mod Max_;
end;

procedure TMaskCore.Init(out Detail: string);
var
  probe: USystemString;
begin
  // Smoke the library on a known good and a known bad pair before the corpus
  // is built; a masker that cannot tell these apart measures nothing.
  FMasker.Reset_;
  probe := FMasker.Mask_(WideOf_('call 13800138000'));
  FMs := 0;
  Ready_ := (Pos('13800138000', Utf8Of_(probe)) = 0) and
    (FMasker.Scan_(WideOf_('order 202411280001')) = 0) and
    (FMasker.Scan_(WideOf_('due 2024-11-28')) = 0);
  if Ready_ then
      Detail := 'rules=' + IntToStr(FMasker.RuleCount_) + ' smoke ok'
  else
      Detail := 'masker smoke failed on 511 init';
end;

function TMaskCore.PhoneOf_(const Salt_: Integer): string;
begin
  Result := '1' + IntToStr(3 + (Salt_ mod 7)) +
    Format('%.9d', [100000000 + NextRand_(899999999)]);
end;

function TMaskCore.IdOf_(const Salt_: Integer): string;
var
  birth, seq: string;
begin
  // A province code, a birth date that exists, a sequence, then the checksum.
  birth := Format('%.4d%.2d%.2d', [1950 + NextRand_(55), 1 + NextRand_(12),
    1 + NextRand_(28)]);
  seq := Format('%.3d', [100 + NextRand_(899)]);
  Result := '110105' + birth + seq + '5';
  Result := Copy(Result, 1, 17);
  Result := Result + IdCheckChar(Result);
end;

function TMaskCore.CardOf_(const Salt_: Integer): string;
var
  base: string;
  body: Int64;
begin
  { The Delphi source wrote NextRand_(99999999999) against an Integer
    parameter; that constant is truncated to 32 bits and FPC 3.2.2 says so
    outright ("99999999999 must be between -2147483648 and 2147483647").  The
    generator is 31 bit wide anyway, so the eleven digit body is built from two
    draws that both fit, which keeps the number deterministic and the card
    sixteen digits long. }
  body := Int64(NextRand_(100000)) * 1000000 + NextRand_(1000000);
  base := '6222' + Format('%.11d', [body]);
  base := Copy(base, 1, 15);
  Result := base + LuhnDigit(base);
end;

function TMaskCore.EmailOf_(const Salt_: Integer): string;
const
  Domains: array [0 .. 4] of string =
    ('qq.com', '163.com', 'example.com', 'shop.cn', 'mail.cn');
begin
  Result := 'user' + IntToStr(10 + Salt_) + '@' + Domains[Salt_ mod 5];
end;

function TMaskCore.PlateOf_(const Salt_: Integer): string;
const
  Prov: array [0 .. 5] of string = ('川', '京', '沪', '津', '渝', '冀');
  Letters: array [0 .. 9] of Char =
    ('A', 'B', 'C', 'D', 'E', 'F', 'G', 'H', 'J', 'K');
begin
  Result := Prov[Salt_ mod 6] + Letters[Salt_ mod 10] +
    Format('%.5d', [10000 + NextRand_(89999)]);
end;

// Four shapes that look like personal data to a lazy rule and are not: a
// twelve digit order id, an amount with a thousands separator, a date, a batch
// code.  The exact strings are recorded on the document, so the check looks
// for what was written instead of rebuilding it and hoping.
procedure TMaskCore.GenerateDocs;
var
  i, k, n, kindSel: Integer;
  s, decoy: string;
  plant: TPlant;
  parts: array [0 .. DECOY_COUNT - 1] of string;
  dirtySeq: Integer;
begin
  SetLength(Docs, DOC_COUNT);
  FSeed := 511;
  PlantTotal := 0;
  dirtySeq := 0;
  DocCount_ := DOC_COUNT;
  for i := 0 to DOC_COUNT - 1 do
    begin
      Docs[i].Index := i;
      Docs[i].Masked := '';
      Docs[i].DecoyOk := False;
      Docs[i].DecoyMasked := 0;
      Docs[i].OverMasked := 0;
      Docs[i].GoneCount := 0;
      Docs[i].Plants := nil;
      Docs[i].Decoys := nil;
      parts[0] := Format('%.12d', [202411280000 + (i * 137) mod 99999]);
      parts[1] := Format('%d,%03d.00', [100 + i mod 900, 100 + (i * 7) mod 899]);
      parts[2] := Format('2024-%.2d-%.2d', [1 + i mod 12, 1 + (i * 3) mod 28]);
      parts[3] := Format('B%.8d', [20241128 + i mod 100]);
      decoy := '订单号 ' + parts[0] + '，金额 ' + parts[1] + ' 元，日期 ' +
        parts[2] + '，批次 ' + parts[3] + '。';
      SetLength(Docs[i].Decoys, DECOY_COUNT);
      for k := 0 to DECOY_COUNT - 1 do
          Docs[i].Decoys[k] := parts[k];
      s := SURNAMES[i mod 6] + '先生/女士您好：';
      // Clean documents are interleaved, not parked at the top: a grid whose
      // first screen is all "nothing to do" teaches the reader nothing.
      if (i mod 6) = 0 then
        begin
          // Clean documents carry the decoys and nothing personal.  The desk
          // must leave every character of them alone.
          Docs[i].DirtyIndex := -1;
          s := s + '您的' + decoy + '已处理完毕，请查收。';
          Docs[i].Text := s;
          Continue;
        end;
      Inc(dirtySeq);
      Docs[i].DirtyIndex := dirtySeq;
      n := 1 + (i mod 3);
      SetLength(Docs[i].Plants, n);
      for k := 0 to n - 1 do
        begin
          kindSel := (i + k * 3) mod 5;
          case kindSel of
            0: plant.Kind := pkPhone;
            1: plant.Kind := pkIdCard;
            2: plant.Kind := pkBankCard;
            3: plant.Kind := pkEmail;
          else
            plant.Kind := pkPlate;
          end;
          case plant.Kind of
            pkPhone: plant.Raw := PhoneOf_(i + k);
            pkIdCard: plant.Raw := IdOf_(i + k);
            pkBankCard: plant.Raw := CardOf_(i + k);
            pkEmail: plant.Raw := EmailOf_(i + k);
          else
            plant.Raw := PlateOf_(i + k);
          end;
          Docs[i].Plants[k] := plant;
          Inc(PlantTotal);
          case k of
            0: s := s + '联系电话 ' + plant.Raw + '，';
            1: s := s + '证件号 ' + plant.Raw + '，';
          else
            s := s + '补充信息 ' + plant.Raw + '，';
          end;
        end;
      // Two decoys that a checksum-free rule would mask: an 18 digit number
      // with the wrong check character, and a 19 digit number that fails Luhn.
      s := s + '（旧号 110105194912310021 已停用，另一串 6222021234567890123 不是卡）。';
      s := s + '您的' + decoy + '已处理完毕。';
      Docs[i].Text := s;
    end;
end;

procedure TMaskCore.MaskAll;
var
  i, k: Integer;
  gone, over, decoyMasked: Integer;
  t0: TDateTime;
  masked, maskedUtf8: string;
  ok: Boolean;
begin
  t0 := Now;
  PlantTotal := 0;
  GoneTotal := 0;
  OverTotal := 0;
  DecoyTotal := 0;
  DecoyKept := 0;
  CleanPassed := 0;
  CleanChanged := 0;
  for i := 0 to High(Docs) do
    begin
      maskedUtf8 := Utf8Of_(FMasker.Mask_(WideOf_(Docs[i].Text)));
      masked := maskedUtf8;
      Docs[i].Masked := masked;
      gone := 0;
      for k := 0 to High(Docs[i].Plants) do
        begin
          Inc(PlantTotal);
          if Pos(Docs[i].Plants[k].Raw, masked) = 0 then
              Inc(gone);
        end;
      Inc(GoneTotal, gone);
      Docs[i].GoneCount := gone;
      // Spans that were masked while nothing was planted there: the hits of
      // the masker minus the plants that sit inside a hit.
      over := FMasker.Scan_(WideOf_(Docs[i].Text)) - Length(Docs[i].Plants);
      if over < 0 then
          over := 0;
      Docs[i].OverMasked := over;
      Inc(OverTotal, over);
      // Decoys: order id, amount, date, batch.  Each must still be readable.
      decoyMasked := 0;
      for k := 0 to High(Docs[i].Decoys) do
        if Pos(Docs[i].Decoys[k], masked) = 0 then
            Inc(decoyMasked);
      Inc(DecoyTotal, DECOY_COUNT);
      DecoyKept := DecoyKept + (DECOY_COUNT - decoyMasked);
      Docs[i].DecoyMasked := decoyMasked;
      Docs[i].DecoyOk := decoyMasked = 0;
      if Docs[i].DirtyIndex < 0 then
        begin
          ok := masked = Docs[i].Text;
          if ok then
              Inc(CleanPassed)
          else
              Inc(CleanChanged);
          Docs[i].DecoyOk := ok;
        end;
    end;
  Ms := MilliSecondsBetween(Now, t0);
end;

function TMaskCore.KindCount_(const Kind_: TNLP_PiiKind): Integer;
var
  i, k: Integer;
begin
  Result := 0;
  for i := 0 to High(Docs) do
    for k := 0 to High(Docs[i].Plants) do
      if Docs[i].Plants[k].Kind = Kind_ then
          Inc(Result);
end;

function TMaskCore.KindGone_(const Kind_: TNLP_PiiKind): Integer;
var
  i, k: Integer;
begin
  Result := 0;
  for i := 0 to High(Docs) do
    for k := 0 to High(Docs[i].Plants) do
      if Docs[i].Plants[k].Kind = Kind_ then
        if Pos(Docs[i].Plants[k].Raw, Docs[i].Masked) = 0 then
            Inc(Result);
end;

function TMaskCore.KindName_(const Kind_: TNLP_PiiKind): string;
begin
  Result := Utf8Of_(NLP_PiiKindName_(Kind_));
end;

function TMaskCore.MaskedSample_(const Index: Integer): string;
begin
  if (Index >= 0) and (Index <= High(Docs)) then
      Result := Docs[Index].Masked
  else
      Result := '';
end;

{ The mask shape for one value, straight from the free functions: MaskOf_ is
  private to the masker, and rebuilding the shape here instead of asking the
  library would test this unit, not the library. }
function TMaskCore.ExpectedMask_(const Kind_: TNLP_PiiKind;
  const Raw_: string): string;
var
  w: USystemString;
begin
  w := WideOf_(Raw_);
  case Kind_ of
    pkPhone: Result := Utf8Of_(NLP_MaskPhone_(w));
    pkIdCard: Result := Utf8Of_(NLP_MaskIdCard_(w));
    pkBankCard: Result := Utf8Of_(NLP_MaskBankCard_(w));
    pkEmail: Result := Utf8Of_(NLP_MaskEmail_(w));
  else
    Result := Utf8Of_(NLP_MaskPlate_(w));
  end;
end;

function TMaskCore.SummaryLine: string;
begin
  Result := Format('汇总：%d 篇（脏 %d / 干净 %d）· 植入 %d 处，已遮蔽 %d · 多遮 %d 处 · 诱饵保住 %d/%d · 干净篇被改 %d/%d · %d ms',
    [DocCount_, DocCount_ - CLEAN_DOCS, CLEAN_DOCS, PlantTotal, GoneTotal,
     OverTotal, DecoyKept, DecoyTotal, CleanChanged, CLEAN_DOCS, Ms]);
end;

function TMaskCore.ExportCsv(const FileName: string; out Detail: string): Boolean;
var
  lines: TStringList;
  i, k: Integer;
  plantText: string;
begin
  Detail := '';
  lines := TStringList.Create;
  try
    lines.Add('序号,是否脏,植入的个人信息,脱敏后,原文,是否遮蔽,诱饵未动,多余遮蔽');
    for i := 0 to High(Docs) do
      begin
        plantText := '';
        for k := 0 to High(Docs[i].Plants) do
          begin
            if plantText <> '' then
                plantText := plantText + ' ';
            plantText := plantText + Docs[i].Plants[k].Raw;
          end;
        if plantText = '' then
            plantText := '(无)';
        { Every text field is quoted: an amount such as 100,100.00 carries a
          comma, and an unquoted field turned the whole table ragged. }
        lines.Add(Format('%d,%s,"%s","%s","%s",%s,%s,%d',
          [Docs[i].Index, BoolToStr(Docs[i].DirtyIndex >= 0, True),
           StringReplace(plantText, '"', '""', [rfReplaceAll]),
           StringReplace(Docs[i].Masked, '"', '""', [rfReplaceAll]),
           StringReplace(Docs[i].Text, '"', '""', [rfReplaceAll]),
           BoolToStr(Docs[i].GoneCount = Length(Docs[i].Plants), True),
           BoolToStr(Docs[i].DecoyOk, True), Docs[i].OverMasked]));
      end;
    lines.SaveToFile(FileName, TEncoding.UTF8);
    Result := FileExists(FileName);
    if not Result then
        Detail := 'cannot write ' + FileName;
  finally
    lines.Free;
  end;
end;

end.
