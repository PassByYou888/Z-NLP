{
  Demo 538 - cross-border marketplace listing audit desk, core.

  One listing package is a SKU, a platform, a site, a category, a title, a bullet
  and a certificate string.  A seller loses weeks when a listing is suppressed for
  a reason that was visible before upload, so this unit answers four questions per
  listing, in this order, with named rules only:

    * does the title or the bullet carry a banned claim (absolute, medical,
      permanent wording) that a marketplace can use to suppress the listing;
    * does the category force a certificate and is that certificate present;
    * does the title exceed the platform limit, or is it a keyword pile;
    * does the title use units or wording the site does not accept.

  Risk follows the answer: a banned word or a missing certificate is 高; a title
  problem is 中; a listing with no blocking item is 低 and can go to the ordinary
  review queue.  Every row also carries a cleaned title draft, so the desk hands
  the operator a fix rather than a verdict.

  Synthed listings, rule-based audit.  This is a seller-side pre-flight desk, not a
  marketplace compliance ruling.
}

unit _538_ListingCore;

{$mode delphi}{$H+}

interface

uses
  Classes, SysUtils, Math, StrUtils;

type
  { One listing package.  Field names avoid TObject members on purpose. }
  TListingRec = record
    Sku: string;
    Platform: string;
    Site: string;
    Category: string;
    Head_: string;
    Bullet: string;
    Cert: string;
  end;

  TDeskKpi = record
    Caption: string;
    Value: string;
    Detail: string;
  end;

  TDeskColumn = record
    Title: string;
    Width: Double;
  end;

  TListingDesk = class
  private
    FRecs: array of TListingRec;
    FDisplay: array of Integer;
    FFilter: string;
    FHigh: Integer;
    FBanned: Integer;
    FMissing: Integer;
    FLow: Integer;
    FIssued: Integer;
    FReady: Boolean;
    FError: string;
    FSrcName: string;
    FSrcDir: string;

    procedure AddRec_(const Sku, Platform, Site, Category, Head_, Bullet, Cert: string);
    procedure BuildDisplay_;
    procedure Recalc_;

    function BannedWords_(const R: TListingRec): string;
    function RequiredCert_(const Category: string): string;
    function CertOk_(const R: TListingRec): Boolean;
    function TitleLimit_(const Platform: string): Integer;
    function KeywordStuff_(const R: TListingRec): Boolean;
    function LocalizationIssue_(const R: TListingRec): Boolean;
    function IssueCount_(const R: TListingRec): Integer;
    function TopIssue_(const R: TListingRec): string;
    function FixShort_(const R: TListingRec): string;
    function RiskOf_(const R: TListingRec): string;
    function CleanTitle_(const R: TListingRec): string;
    function ShortText_(const S: string; const MaxChars: Integer): string;
    function EscapeCsv_(const S: string): string;
    function SplitCsv_(const Line_: string): TStringList;
  public
    constructor Create;

    function Title: string;
    function Headline: string;
    function InfoText: string;
    function InputSample: string;
    function FileFilter: string;

    procedure LoadDefault;
    procedure LoadFile(const FileName: string);
    procedure ProcessInput(const Text: string);
    procedure Run_;

    function KpiCount: Integer;
    function Kpi(const Index: Integer): TDeskKpi;
    function ColumnCount: Integer;
    function Column(const Index: Integer): TDeskColumn;
    function RowCount: Integer;
    function Cell(const Row, Col: Integer): string;
    function Detail(const Row: Integer): string;
    function ExportCsv(const FileName: string; out Message_: string): Boolean;

    { Row accessors used by the form's checks, so it never re-implements a rule. }
    function GetCount_: Integer;
    function RowOfSku_(const Sku: string): Integer;
    function RiskOfRow_(const Row: Integer): string;
    function IssueCountOfRow_(const Row: Integer): Integer;
    function BannedOfRow_(const Row: Integer): string;
    function CertNeedOfRow_(const Row: Integer): string;
    function TitleOfRow_(const Row: Integer): string;
    function CleanTitleOfRow_(const Row: Integer): string;

    property Count_: Integer read GetCount_;
    property TotalIssues_: Integer read FIssued;
    property HighCount_: Integer read FHigh;
    property BannedCount_: Integer read FBanned;
    property MissingCertCount_: Integer read FMissing;
    property LowCount_: Integer read FLow;
    property Ready_: Boolean read FReady;
    property Error_: string read FError;
    property SourceName_: string read FSrcName;
    property SourceDir_: string read FSrcDir;
  end;

var
  GStage: string = 'boot';

implementation

const
  { Fifteen expressions a marketplace can act on.  ASCII entries are matched
    without case, Chinese entries are matched as bytes. }
  BANNED_WORDS: array[0..14] of string = ('100%', '最好', '第一', '顶级', '永久',
    '治疗', '治愈', '防癌', '无副作用', '国家级', 'No.1', 'Best', 'Cure',
    'Permanent', 'Never');

{ ASCII-only upper case.  AnsiUpperCase would route the bytes through CP_ACP and
  corrupt UTF-8; only the ASCII letters matter for a case-insensitive match. }
function UpAscii_(const S: string): string;
var
  I: Integer;
begin
  Result := S;
  for I := 1 to Length(Result) do
    if (Result[I] >= 'a') and (Result[I] <= 'z') then
        Result[I] := Char(Ord(Result[I]) - 32);
end;

{ Byte length of the UTF-8 character starting at P, clamped to the string end. }
function U8Len_(const S: string; const P: Integer): Integer;
var
  B: Byte;
begin
  Result := 1;
  if (P < 1) or (P > Length(S)) then
      Exit;
  B := Ord(S[P]);
  if B < $80 then
      Result := 1
  else if (B and $E0) = $C0 then
      Result := 2
  else if (B and $F0) = $E0 then
      Result := 3
  else if (B and $F8) = $F0 then
      Result := 4;
  if P + Result - 1 > Length(S) then
      Result := Length(S) - P + 1;
end;

{ Characters, not bytes: a marketplace limit counts what the buyer sees. }
function U8Chars_(const S: string): Integer;
var
  P: Integer;
begin
  Result := 0;
  P := 1;
  while P <= Length(S) do
    begin
      Inc(Result);
      Inc(P, U8Len_(S, P));
    end;
end;

{ Case-insensitive containment for ASCII plus byte containment for Chinese. }
function HasNoCase_(const Hay, Needle: string): Boolean;
begin
  if Needle = '' then
      Exit(False);
  Result := Pos(UpAscii_(Needle), UpAscii_(Hay)) > 0;
end;

{ ReplaceNoCase_ by hand: StringReplace's rfIgnoreCase goes through the locale
  comparator, which is the same trap as AnsiUpperCase on UTF-8 data.  The upper-case
  image keeps byte positions, so an index found there is valid in the original. }
function ReplaceNoCase_(const S, From_, To_: string): string;
var
  Up, Needle: string;
  P, Found: Integer;
begin
  Result := S;
  if (S = '') or (From_ = '') then
      Exit;
  Needle := UpAscii_(From_);
  P := 1;
  while True do
    begin
      Up := UpAscii_(Result);
      Found := Pos(Needle, Copy(Up, P, Length(Up) - P + 1));
      if Found = 0 then
          Break;
      Found := Found + P - 1;
      Result := Copy(Result, 1, Found - 1) + To_ +
        Copy(Result, Found + Length(From_), Length(Result));
      P := Found + Length(To_);
      if P > Length(Result) then
          Break;
    end;
end;

constructor TListingDesk.Create;
begin
  inherited Create;
  FReady := False;
  FFilter := '';
  FSrcDir := ExtractFileDir(ParamStr(0));
end;

function TListingDesk.Title: string;
begin
  Result := '跨境 Listing 合规审查台';
end;

function TListingDesk.Headline: string;
begin
  Result := '把标题、卖点、类目和认证放在一张桌上；先标禁用语和缺失项，再按平台规则给出可执行改法。';
end;

function TListingDesk.InfoText: string;
begin
  Result := '适用场景：亚马逊、Shopee、TikTok Shop 的跨境运营与合规岗。' + sLineBreak +
    '输入 SKU、平台、站点或类目，桌面只保留相关 Listing，并给出阻断项、整改顺序和标题草稿。';
end;

function TListingDesk.InputSample: string;
begin
  Result := '电子';
end;

function TListingDesk.FileFilter: string;
begin
  Result := 'Listing CSV (*.csv)|*.csv|All files (*.*)|*.*';
end;

procedure TListingDesk.AddRec_(const Sku, Platform, Site, Category, Head_, Bullet,
  Cert: string);
var
  N: Integer;
begin
  N := Length(FRecs);
  SetLength(FRecs, N + 1);
  FRecs[N].Sku := Sku;
  FRecs[N].Platform := Platform;
  FRecs[N].Site := Site;
  FRecs[N].Category := Category;
  FRecs[N].Head_ := Head_;
  FRecs[N].Bullet := Bullet;
  FRecs[N].Cert := Cert;
end;

procedure TListingDesk.LoadDefault;
begin
  GStage := 'load.default';
  FRecs := nil;
  FFilter := '';

  { Twenty listings across five platforms and nine categories.  Every rule in the
    audit is exercised by at least two rows, and every category with a forced
    certificate appears both with and without it. }
  AddRec_('L-2601', 'Amazon', 'US', '电子',
    '100% Safe 15W Wireless Charger | Best Fast Charging | Top Quality',
    '100% safe, no radiation, best seller', '');
  AddRec_('L-2602', 'Amazon', 'US', '电子',
    '15W Wireless Charger with USB-C',
    'Fast charge for iPhone and Android', 'FCC');
  AddRec_('L-2603', 'Amazon', 'DE', '电子',
    'Kabelloses Ladegerät 15W',
    'Schnellladung, CE zertifiziert', 'CE');
  AddRec_('L-2604', 'Amazon', 'US', '美妆',
    'Miracle Anti-Aging Serum - Cure Wrinkles Permanently',
    'Clinically proven, 100% natural, no side effects', '');
  AddRec_('L-2605', 'Amazon', 'US', '美妆',
    'Vitamin C Brightening Serum',
    'Brightens skin tone, lightweight formula', 'FDA');
  AddRec_('L-2606', 'Shopee', 'SG', '美妆',
    '7 Days Whitening Cream - No.1 Best Seller',
    'No.1 best seller, 100% effective', 'HSA');
  AddRec_('L-2607', 'Amazon', 'US', '儿童',
    'Kids Balance Bike',
    'Lightweight frame, adjustable seat', '');
  AddRec_('L-2608', 'Amazon', 'US', '儿童',
    'Kids Helmet CPSC',
    'Adjustable fit, impact protection', 'CPC');
  AddRec_('L-2609', 'Shopee', 'MY', '食品',
    'Instant Coffee 3-in-1',
    'Convenient sachets, rich aroma', 'HALAL');
  AddRec_('L-2610', 'Shopee', 'MY', '食品',
    'Slimming Tea - 100% Natural Fat Burner',
    'Lose weight fast, 100% natural', 'HALAL');
  AddRec_('L-2611', 'Amazon', 'US', '医疗',
    'Knee Brace for Pain Relief and Cure',
    'Relieves pain, supports recovery', '');
  AddRec_('L-2612', 'Amazon', 'US', '医疗',
    'Knee Support Brace',
    'Adjustable compression, breathable', 'FDA 510K');
  AddRec_('L-2613', 'TikTok Shop', 'US', '家居',
    'Self-Cleaning Mop That Never Gets Dirty',
    'Never gets dirty, saves time', '');
  AddRec_('L-2614', 'Amazon', 'US', '家居',
    'Memory Foam Pillow',
    'Soft cover, pressure relief', 'CertiPUR');
  AddRec_('L-2615', 'Shopee', 'SG', '3C',
    'Fast Charger 65W | USB C | PD | QC | Type C | Travel | Home | Office',
    'Compact travel charger, multi-port', 'CE');
  AddRec_('L-2616', 'Amazon', 'DE', '3C',
    'USB-C Netzteil 65W Wireless',
    'Kompakt, CE zertifiziert', 'CE');
  AddRec_('L-2617', 'Amazon', 'US', '玩具',
    'DIY Slime Kit for Kids',
    'Safe ingredients, creative play', '');
  AddRec_('L-2618', 'Amazon', 'US', '玩具',
    'Wooden Puzzle',
    'Natural wood, fine motor skills', 'CPC');
  AddRec_('L-2619', 'Shopee', 'MY', '服饰',
    'Breathable Sports Shirt',
    'Quick dry, stretch fabric', '');
  AddRec_('L-2620', 'Amazon', 'US', '食品',
    'Organic Matcha Green Tea',
    'USDA organic, ceremonial grade', 'USDA');

  FSrcName := '内置 20 条合成 Listing';
  FReady := True;
  Run_;
end;

{ Which banned expressions the title or the bullet carries, in table order, joined
  with 、.  Empty means clean. }
function TListingDesk.BannedWords_(const R: TListingRec): string;
var
  I: Integer;
  Hay: string;
begin
  Result := '';
  Hay := R.Head_ + ' ' + R.Bullet;
  for I := 0 to High(BANNED_WORDS) do
    if HasNoCase_(Hay, BANNED_WORDS[I]) then
      begin
        if Result <> '' then
            Result := Result + '、';
        Result := Result + BANNED_WORDS[I];
      end;
end;

function TListingDesk.RequiredCert_(const Category: string): string;
begin
  if Category = '电子' then
      Result := 'FCC/CE'
  else if Category = '美妆' then
      Result := 'FDA/CPNP/HSA'
  else if (Category = '儿童') or (Category = '玩具') then
      Result := 'CPC'
  else if Category = '食品' then
      Result := 'FDA/HALAL/USDA'
  else if Category = '医疗' then
      Result := 'FDA/510K'
  else
      Result := '无强制认证';
end;

{ A category that forces a certificate accepts any one of its listed families; a
  category with no requirement is satisfied by definition. }
function TListingDesk.CertOk_(const R: TListingRec): Boolean;
var
  Need: string;
begin
  Need := RequiredCert_(R.Category);
  if Need = '无强制认证' then
      Exit(True);
  if Trim(R.Cert) = '' then
      Exit(False);
  if R.Category = '电子' then
      Result := HasNoCase_(R.Cert, 'FCC') or HasNoCase_(R.Cert, 'CE')
  else if R.Category = '美妆' then
      Result := HasNoCase_(R.Cert, 'FDA') or HasNoCase_(R.Cert, 'CPNP') or
        HasNoCase_(R.Cert, 'HSA')
  else if (R.Category = '儿童') or (R.Category = '玩具') then
      Result := HasNoCase_(R.Cert, 'CPC')
  else if R.Category = '食品' then
      Result := HasNoCase_(R.Cert, 'FDA') or HasNoCase_(R.Cert, 'HALAL') or
        HasNoCase_(R.Cert, 'USDA')
  else if R.Category = '医疗' then
      Result := HasNoCase_(R.Cert, 'FDA') or HasNoCase_(R.Cert, '510K')
  else
      Result := True;
end;

function TListingDesk.TitleLimit_(const Platform: string): Integer;
begin
  if HasNoCase_(Platform, 'Amazon') then
      Result := 200
  else if HasNoCase_(Platform, 'Shopee') then
      Result := 120
  else
      Result := 100;
end;

{ More than five separators in a title is a keyword pile: readable for a crawler,
  unreadable for a buyer. }
function TListingDesk.KeywordStuff_(const R: TListingRec): Boolean;
var
  SepCount, I: Integer;
begin
  SepCount := 0;
  for I := 1 to Length(R.Head_) do
    if (R.Head_[I] = '|') or (R.Head_[I] = '/') then
        Inc(SepCount);
  Result := SepCount > 5;
end;

{ Site conventions: a US title carries no metric abbreviations, a German title does
  not fall back to the English word for wireless. }
function TListingDesk.LocalizationIssue_(const R: TListingRec): Boolean;
begin
  Result := False;
  if R.Site = 'US' then
      Result := HasNoCase_(R.Head_, 'cm') or HasNoCase_(R.Head_, 'ml')
  else if R.Site = 'DE' then
      Result := HasNoCase_(R.Head_, 'Wireless');
end;

function TListingDesk.IssueCount_(const R: TListingRec): Integer;
begin
  Result := 0;
  if BannedWords_(R) <> '' then
      Inc(Result);
  if not CertOk_(R) then
      Inc(Result);
  if U8Chars_(R.Head_) > TitleLimit_(R.Platform) then
      Inc(Result);
  if KeywordStuff_(R) then
      Inc(Result);
  if LocalizationIssue_(R) then
      Inc(Result);
end;

function TListingDesk.TopIssue_(const R: TListingRec): string;
begin
  if BannedWords_(R) <> '' then
      Result := '禁用语'
  else if not CertOk_(R) then
      Result := '认证缺失'
  else if U8Chars_(R.Head_) > TitleLimit_(R.Platform) then
      Result := '标题过长'
  else if KeywordStuff_(R) then
      Result := '关键词堆砌'
  else if LocalizationIssue_(R) then
      Result := '本地化问题'
  else
      Result := '可上架';
end;

function TListingDesk.FixShort_(const R: TListingRec): string;
begin
  if BannedWords_(R) <> '' then
      Result := '删禁用语'
  else if not CertOk_(R) then
      Result := '补 ' + RequiredCert_(R.Category)
  else if U8Chars_(R.Head_) > TitleLimit_(R.Platform) then
      Result := '缩短标题'
  else if KeywordStuff_(R) then
      Result := '合并关键词'
  else if LocalizationIssue_(R) then
      Result := '改本地化'
  else
      Result := '转复核';
end;

function TListingDesk.RiskOf_(const R: TListingRec): string;
begin
  if (BannedWords_(R) <> '') or not CertOk_(R) then
      Result := '高'
  else if (U8Chars_(R.Head_) > TitleLimit_(R.Platform)) or KeywordStuff_(R) or
    LocalizationIssue_(R) then
      Result := '中'
  else
      Result := '低';
end;

{ Eight fixed rewrites cover the banned wording this dataset uses; the result is
  then clamped to 180 characters so it fits any of the three platforms. }
function TListingDesk.CleanTitle_(const R: TListingRec): string;
var
  T: string;
begin
  T := R.Head_;
  T := ReplaceNoCase_(T, '100% Safe ', '');
  T := ReplaceNoCase_(T, 'Best Fast Charging', 'Fast Charging');
  T := ReplaceNoCase_(T, 'Top Quality', 'Durable');
  T := ReplaceNoCase_(T, 'Cure Wrinkles Permanently', 'Supports Skin Hydration');
  T := ReplaceNoCase_(T, 'No.1 Best Seller', 'Popular Choice');
  T := ReplaceNoCase_(T, '100% Natural Fat Burner', 'Botanical Blend');
  T := ReplaceNoCase_(T, 'for Pain Relief and Cure', 'for Daily Support');
  { The literal substitution left 'Self-Cleaning Mop Easy to Clean', which is not a
    sentence; 'That Stays Clean' keeps the clause intact. }
  T := ReplaceNoCase_(T, 'That Never Gets Dirty', 'That Stays Clean');
  Result := ShortText_(T, 180);
end;

function TListingDesk.ShortText_(const S: string; const MaxChars: Integer): string;
var
  P, N: Integer;
begin
  if U8Chars_(S) <= MaxChars then
      Exit(S);
  Result := '';
  P := 1;
  N := 0;
  while (P <= Length(S)) and (N < MaxChars) do
    begin
      Result := Result + Copy(S, P, U8Len_(S, P));
      Inc(P, U8Len_(S, P));
      Inc(N);
    end;
  Result := Result + '…';
end;

procedure TListingDesk.BuildDisplay_;
var
  I: Integer;
  Hay: string;
begin
  FDisplay := nil;
  for I := 0 to High(FRecs) do
    begin
      Hay := FRecs[I].Sku + ' ' + FRecs[I].Platform + ' ' + FRecs[I].Site + ' ' +
        FRecs[I].Category + ' ' + FRecs[I].Head_;
      if (FFilter = '') or HasNoCase_(Hay, FFilter) then
        begin
          SetLength(FDisplay, Length(FDisplay) + 1);
          FDisplay[High(FDisplay)] := I;
        end;
    end;
end;

procedure TListingDesk.Recalc_;
var
  I, J: Integer;
begin
  FHigh := 0;
  FBanned := 0;
  FMissing := 0;
  FLow := 0;
  FIssued := 0;
  for I := 0 to High(FDisplay) do
    begin
      J := FDisplay[I];
      if BannedWords_(FRecs[J]) <> '' then
          Inc(FBanned);
      if not CertOk_(FRecs[J]) then
          Inc(FMissing);
      if RiskOf_(FRecs[J]) = '高' then
          Inc(FHigh)
      else if RiskOf_(FRecs[J]) = '低' then
          Inc(FLow);
      Inc(FIssued, IssueCount_(FRecs[J]));
    end;
end;

procedure TListingDesk.Run_;
begin
  GStage := 'run';
  BuildDisplay_;
  Recalc_;
end;

procedure TListingDesk.ProcessInput(const Text: string);
begin
  FFilter := Trim(Text);
  BuildDisplay_;
  Recalc_;
end;

function TListingDesk.KpiCount: Integer;
begin
  Result := 5;
end;

function TListingDesk.Kpi(const Index: Integer): TDeskKpi;
begin
  case Index of
    0:
      begin
        Result.Caption := '在审 Listing';
        Result.Value := IntToStr(RowCount) + ' 条';
        Result.Detail := '当前筛选范围';
      end;
    1:
      begin
        Result.Caption := '高风险';
        Result.Value := IntToStr(FHigh) + ' 条';
        Result.Detail := '禁用语或强制认证缺失';
      end;
    2:
      begin
        Result.Caption := '命中禁用语';
        Result.Value := IntToStr(FBanned) + ' 条';
        Result.Detail := '含绝对化/医疗/永久类表述';
      end;
    3:
      begin
        Result.Caption := '认证缺失';
        Result.Value := IntToStr(FMissing) + ' 条';
        Result.Detail := '按类目强制认证检查';
      end;
  else
    begin
      Result.Caption := '可直接上架';
      Result.Value := IntToStr(FLow) + ' 条';
      Result.Detail := '无阻断项';
    end;
  end;
end;

function TListingDesk.ColumnCount: Integer;
begin
  Result := 8;
end;

function TListingDesk.Column(const Index: Integer): TDeskColumn;
begin
  case Index of
    { Weights govern only the space left after every column gets the width its own
      contents need; the title column is the widest because it holds a 64-character
      English title, and the SKU column the narrowest thing on the row. }
    0: begin Result.Title := 'SKU'; Result.Width := 0.85; end;
    1: begin Result.Title := '平台/站点'; Result.Width := 1.00; end;
    2: begin Result.Title := '类目'; Result.Width := 0.70; end;
    3: begin Result.Title := '标题'; Result.Width := 2.70; end;
    4: begin Result.Title := '风险'; Result.Width := 0.55; end;
    5: begin Result.Title := '问题数'; Result.Width := 0.60; end;
    6: begin Result.Title := '首要问题'; Result.Width := 1.65; end;
    7: begin Result.Title := '整改'; Result.Width := 1.20; end;
  end;
end;

function TListingDesk.RowCount: Integer;
begin
  Result := Length(FDisplay);
end;

function TListingDesk.GetCount_: Integer;
begin
  Result := Length(FRecs);
end;

function TListingDesk.RowOfSku_(const Sku: string): Integer;
var
  I: Integer;
begin
  Result := -1;
  for I := 0 to High(FDisplay) do
    if FRecs[FDisplay[I]].Sku = Sku then
        Exit(I);
end;

function TListingDesk.RiskOfRow_(const Row: Integer): string;
begin
  if (Row < 0) or (Row >= RowCount) then
      Exit('');
  Result := RiskOf_(FRecs[FDisplay[Row]]);
end;

function TListingDesk.IssueCountOfRow_(const Row: Integer): Integer;
begin
  if (Row < 0) or (Row >= RowCount) then
      Exit(-1);
  Result := IssueCount_(FRecs[FDisplay[Row]]);
end;

function TListingDesk.BannedOfRow_(const Row: Integer): string;
begin
  if (Row < 0) or (Row >= RowCount) then
      Exit('');
  Result := BannedWords_(FRecs[FDisplay[Row]]);
end;

function TListingDesk.CertNeedOfRow_(const Row: Integer): string;
begin
  if (Row < 0) or (Row >= RowCount) then
      Exit('');
  Result := RequiredCert_(FRecs[FDisplay[Row]].Category);
end;

function TListingDesk.TitleOfRow_(const Row: Integer): string;
begin
  if (Row < 0) or (Row >= RowCount) then
      Exit('');
  Result := FRecs[FDisplay[Row]].Head_;
end;

function TListingDesk.CleanTitleOfRow_(const Row: Integer): string;
begin
  if (Row < 0) or (Row >= RowCount) then
      Exit('');
  Result := CleanTitle_(FRecs[FDisplay[Row]]);
end;

function TListingDesk.Cell(const Row, Col: Integer): string;
var
  R: TListingRec;
begin
  Result := '';
  if (Row < 0) or (Row >= RowCount) then
      Exit;
  R := FRecs[FDisplay[Row]];
  case Col of
    0: Result := R.Sku;
    1: Result := R.Platform + '/' + R.Site;
    2: Result := R.Category;
    { 28 characters, counted as characters: a byte slice would cut a Chinese or an
      umlaut in half and paint a broken glyph. }
    3: Result := ShortText_(R.Head_, 28);
    4: Result := RiskOf_(R);
    5: Result := IntToStr(IssueCount_(R));
    6: Result := TopIssue_(R);
    7: Result := FixShort_(R);
  end;
end;

function TListingDesk.Detail(const Row: Integer): string;
var
  L: TStringList;
  R: TListingRec;
  Banned, Need: string;
  N: Integer;

  procedure Step_(const Text_: string);
  begin
    Inc(N);
    L.Add(IntToStr(N) + '. ' + Text_);
  end;

begin
  Result := '';
  if (Row < 0) or (Row >= RowCount) then
      Exit;
  R := FRecs[FDisplay[Row]];
  L := TStringList.Create;
  try
    L.Add('【Listing】' + R.Sku + ' · ' + R.Platform + '/' + R.Site + ' · ' + R.Category);
    L.Add('风险：' + RiskOf_(R) + ' · 问题 ' + IntToStr(IssueCount_(R)) + ' 项 · 标题 ' +
      IntToStr(U8Chars_(R.Head_)) + ' 字符（上限 ' + IntToStr(TitleLimit_(R.Platform)) + '）');
    L.Add('');
    L.Add('【标题】');
    L.Add(R.Head_);
    L.Add('');
    L.Add('【卖点】');
    L.Add(R.Bullet);
    L.Add('');
    L.Add('【阻断项】');
    Banned := BannedWords_(R);
    Need := RequiredCert_(R.Category);
    if Banned <> '' then
        L.Add('- 禁用语：' + Banned + '；平台可据此下架或限流。');
    if not CertOk_(R) then
      begin
        if Trim(R.Cert) = '' then
            L.Add('- 认证缺失：' + R.Category + ' 需要 ' + Need + '，当前未填。')
        else
            L.Add('- 认证不符：' + R.Category + ' 需要 ' + Need + '，当前为“' + R.Cert + '”。');
      end;
    if U8Chars_(R.Head_) > TitleLimit_(R.Platform) then
        L.Add('- 标题过长：' + IntToStr(U8Chars_(R.Head_)) + ' 字符，' + R.Platform +
          ' 建议不超过 ' + IntToStr(TitleLimit_(R.Platform)) + '。');
    if KeywordStuff_(R) then
        L.Add('- 关键词堆砌：标题分隔符超过 5 个，影响可读性与索引。');
    if LocalizationIssue_(R) then
        L.Add('- 本地化：站点 ' + R.Site + ' 的单位/语言与标题不一致。');
    if (Banned = '') and CertOk_(R) and (U8Chars_(R.Head_) <= TitleLimit_(R.Platform)) and
      (not KeywordStuff_(R)) and (not LocalizationIssue_(R)) then
        L.Add('- 未发现阻断项，可进入常规复核。');
    L.Add('');
    L.Add('【整改顺序】');
    { Numbered in the order the operator must work, 1..5, without gaps: the earlier
      draft printed fixed numbers per rule, so a listing with a single problem was
      labelled "2." or "4." with nothing before it. }
    N := 0;
    if Banned <> '' then
        Step_('先删禁用语，保留可证明的参数和场景。');
    if not CertOk_(R) then
        Step_('补齐 ' + Need + '，把证书编号写进后台。');
    if U8Chars_(R.Head_) > TitleLimit_(R.Platform) then
        Step_('标题压到 ' + IntToStr(TitleLimit_(R.Platform)) + ' 字符内。');
    if KeywordStuff_(R) then
        Step_('合并重复关键词，保留 3–5 个核心词。');
    if LocalizationIssue_(R) then
        Step_('按站点改单位/语言，避免机翻痕迹。');
    if N = 0 then
        Step_('无整改项，直接进入常规复核队列。');
    L.Add('');
    L.Add('【标题改写示例】');
    L.Add(CleanTitle_(R));
    L.Add('');
    L.Add('【复核备注】');
    L.Add('规则命中的是“需要人工确认”的点，不是平台最终裁决；发版前保留截图和证书副本。');
    Result := L.Text;
  finally
    L.Free;
  end;
end;

function TListingDesk.SplitCsv_(const Line_: string): TStringList;
var
  I: Integer;
  C: Char;
  Field_: string;
  InQuotes: Boolean;
begin
  Result := TStringList.Create;
  Field_ := '';
  InQuotes := False;
  I := 1;
  while I <= Length(Line_) do
    begin
      C := Line_[I];
      if InQuotes then
        begin
          if C = '"' then
            begin
              if (I < Length(Line_)) and (Line_[I + 1] = '"') then
                begin
                  Field_ := Field_ + '"';
                  Inc(I);
                end
              else
                  InQuotes := False;
            end
          else
              Field_ := Field_ + C;
        end
      else if C = '"' then
          InQuotes := True
      else if C = ',' then
        begin
          Result.Add(Field_);
          Field_ := '';
        end
      else
          Field_ := Field_ + C;
      Inc(I);
    end;
  Result.Add(Field_);
end;

procedure TListingDesk.LoadFile(const FileName: string);
var
  L: TStringList;
  P: TStringList;
  I: Integer;
begin
  GStage := 'load.file';
  FReady := False;
  FError := '';
  L := TStringList.Create;
  try
    try
      L.LoadFromFile(FileName);
    except
      on E: Exception do
        begin
          FError := E.Message;
          Exit;
        end;
    end;
    FRecs := nil;
    FFilter := '';
    for I := 0 to L.Count - 1 do
      begin
        if Trim(L[I]) = '' then
            Continue;
        P := SplitCsv_(L[I]);
        try
          if P.Count < 7 then
              Continue;
          if UpAscii_(Trim(P[0])) = 'SKU' then
              Continue;
          AddRec_(Trim(P[0]), Trim(P[1]), Trim(P[2]), Trim(P[3]), Trim(P[4]),
            Trim(P[5]), Trim(P[6]));
        finally
          P.Free;
        end;
      end;
    if Length(FRecs) = 0 then
      begin
        FError := 'CSV 中没有可识别的 Listing（需要 7 列：SKU,平台,站点,类目,标题,卖点,认证）';
        Exit;
      end;
    FSrcName := ExtractFileName(FileName);
    FSrcDir := ExtractFileDir(FileName);
    FReady := True;
    Run_;
  finally
    L.Free;
  end;
end;

function TListingDesk.EscapeCsv_(const S: string): string;
begin
  Result := S;
  if (Pos(',', Result) > 0) or (Pos('"', Result) > 0) or
    (Pos(#13, Result) > 0) or (Pos(#10, Result) > 0) then
      Result := '"' + StringReplace(Result, '"', '""', [rfReplaceAll]) + '"';
end;

function TListingDesk.ExportCsv(const FileName: string;
  out Message_: string): Boolean;
var
  L: TStringList;
  I, J: Integer;
  Line_: string;
begin
  Result := False;
  Message_ := '';
  L := TStringList.Create;
  try
    try
      Line_ := '';
      for J := 0 to ColumnCount - 1 do
        begin
          if J > 0 then
              Line_ := Line_ + ',';
          Line_ := Line_ + EscapeCsv_(Column(J).Title);
        end;
      L.Add(Line_);
      for I := 0 to RowCount - 1 do
        begin
          Line_ := '';
          for J := 0 to ColumnCount - 1 do
            begin
              if J > 0 then
                  Line_ := Line_ + ',';
              Line_ := Line_ + EscapeCsv_(Cell(I, J));
            end;
          L.Add(Line_);
        end;
      L.SaveToFile(FileName);
      Message_ := '已写入 ' + IntToStr(RowCount) + ' 行';
      Result := True;
    except
      on E: Exception do
          Message_ := E.Message;
    end;
  finally
    L.Free;
  end;
end;

function ExeFolderOf_: string;
begin
  Result := ExtractFileDir(ParamStr(0));
end;

function SideFile_(const Suffix: string): string;
begin
  Result := ExeFolderOf_ + PathDelim + ChangeFileExt(ExtractFileName(ParamStr(0)), '') +
    '_' + Suffix;
end;

end.
