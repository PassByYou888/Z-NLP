{
  Demo 528 core - query rewriting and recall comparison.

  The question this desk answers: does a rewrite step actually buy recall?
  A customer writes "我刚退的钱啥时候能回到卡里"; the FAQ says "退款到账时间".
  The two share almost no weighted term, so cosine search returns nothing.
  Normalise the text, replace the spoken phrase with the canonical one, add the
  synonyms the FAQ uses, and the same query finds the article.

  Everything is deterministic: a built-in FAQ of 40 articles, 12 queries, a
  phrase table and a synonym table.  No file is read, no random is used, so the
  numbers printed by --selftest are the numbers the window shows.

  Recall is measured as "is the expected article in the top 3", rank as the
  position of the expected article (0 when it is not in the top 3), and the
  ranking quality as mean reciprocal rank over all 12 queries.

  Lazarus/FPC port notes
  ----------------------
  * The text is UTF-8 here, so the phrase table walk advances by whole
    characters (StepAt_) instead of Inc(P); the byte compare itself is safe
    because every table key is a whole number of characters.
  * TNLP_Normalizer works in USystemString (UTF-16); WideOf_ / Utf8Of_ are the
    only two places that convert, same as demo 509.
  * TNLP_SearchIndex needs a tokenizer, so a TNLP_Pipeline is created first.
}

unit _528_RewriteCore;

{$mode delphi}{$H+}

interface

uses
  Classes, SysUtils, Math, Z.Core, Z.PascalStrings, Z.UPascalStrings,
  Z.NLP.Tables, Z.NLP.Tokenizer, Z.NLP.Vector, Z.NLP.Search, Z.NLP.Normalize,
  Z.NLP.Pipeline;

const
  FAQ_COUNT = 40;
  QUERY_COUNT = 12;
  TOP_N = 3;

type
  TFaqArticle = record
    Title: string;
    Body: string;
  end;

  THit = record
    DocID: Integer;
    Score: Double;
  end;
  THits = array of THit;

  { One query carried through the four rewrite stages.  Each stage is kept, not
    overwritten, because the window shows the chain and a user has to be able to
    see which stage did the work. }
  TRewriteStage = record
    Original: string;    // as the customer typed it
    Norm: string;        // after width / space / punctuation / unit rules
    Phrase: string;      // after the spoken-to-canonical phrase table
    Expanded: string;    // after the synonym expansion
    TermCount: Integer;  // canonical terms the phrase table found
    TermsAdded: Integer; // synonyms appended on top of those terms
  end;

  TQueryResult = record
    Stage: TRewriteStage;
    Before: THits;       // top 3 for the original text
    After: THits;        // top 3 for the rewritten text
    RankBefore: Integer; // 1..3, or 0 when the expected article is not in top 3
    RankAfter: Integer;
    ScoreBefore: Double; // score of the expected article, 0 when absent
    ScoreAfter: Double;
  end;

  TRewriteCore = class
  private
    FIndex: TNLP_SearchIndex;
    FNorm: TNLP_Normalizer;
    FPipeline: TNLP_Pipeline;
    FReady: Boolean;
    FInitReport: string;
    FMs: Integer;
    FResults: array[0..QUERY_COUNT - 1] of TQueryResult;
    FEvalDone: Boolean;
    FBeforeRecall: Integer;
    FAfterRecall: Integer;
    FMrrBefore: Double;
    FMrrAfter: Double;
    FImproved: Integer;
    FUnchanged: Integer;
    FWorsened: Integer;
    FExpandCount: Integer;

    function DocText_(const Idx: Integer): string;
    function RankOf_(const Hits: THits; const DocID: Integer;
      out Score: Double): Integer;
    function JoinTerms_(const Terms: TStringList): string;
    function CanonTerms_(const Text_: string): TStringList;
    function ExpandTerms_(const Terms: TStringList): Integer;
    function TopHits_(const Text_: string): THits;
  public
    constructor Create;
    destructor Destroy; override;

    { Build the index over the built-in FAQ.  Returns False only when the
      tokenizer refuses the text, which would be a library defect, not data. }
    function Prepare_(out Report_: string): Boolean;

    function Ready_: Boolean;
    function DocCount_: Integer;
    function QueryCount_: Integer;
    { Index health, split out of the report string so the window can print them in
      Chinese instead of echoing the English report. }
    function TermCount_: Integer;
    function VectorErrors_: Integer;
    function QueryText_(const Idx: Integer): string;
    function ExpectedDoc_(const Idx: Integer): Integer;
    function ExpectedTitle_(const Idx: Integer): string;
    function DocTitle_(const Idx: Integer): string;
    function DocBody_(const Idx: Integer): string;

    { Runs the four stages for one query and returns the stage record.  Public so
      the window can show the chain before the whole evaluation runs. }
    function Rewrite_(const Idx: Integer): TRewriteStage;

    { Search every query twice and fill the metrics.  Idempotent. }
    procedure Evaluate_;

    function Result_(const Idx: Integer): TQueryResult;
    function Stage_(const Idx: Integer): TRewriteStage;

    property Ready: Boolean read FReady;
    property InitReport: string read FInitReport;
    property BeforeRecall: Integer read FBeforeRecall;
    property AfterRecall: Integer read FAfterRecall;
    property MrrBefore: Double read FMrrBefore;
    property MrrAfter: Double read FMrrAfter;
    property Improved: Integer read FImproved;
    property Unchanged: Integer read FUnchanged;
    property Worsened: Integer read FWorsened;
    property ExpandCount: Integer read FExpandCount;
    property EvalMs: Integer read FMs;

    { The verdict line the footer shows, also the last line of the CSV header
      block, so a reader of the file does not need the window. }
    function SummaryLine_: string;
    { UTF-8 CSV with a header block and one row per query. }
    function WriteCsv_(const FileName: string; out Rows_: Integer): Boolean;
  end;

var
  { Last stage reached by Evaluate_; a crash report cites it, so a failure inside
    the search is not reported as "somewhere in the form". }
  GStage: string = '';

implementation

const
  { Forty short FAQ articles.  The titles are what the desk prints; the title is
    also part of the indexed text, which is why a query that names a topic
    ("发票") can reach the article even when the body words differ. }
  FAQ: array[0..FAQ_COUNT - 1] of TFaqArticle = (
    (Title: '退款到账时间'; Body: '退款申请审核通过后，款项按原支付渠道退回。银行卡退款通常 1 到 3 个工作日到账，第三方支付当天到账。若超过 7 个工作日仍未收到，请提交退款查询工单。'),
    (Title: '退货条件与流程'; Body: '商品签收后 7 天内可申请退货，需保持吊牌完整、不影响二次销售。退货流程：提交申请、审核、寄回、仓库验收、退款。生鲜与定制商品不支持无理由退货。'),
    (Title: '换货规则'; Body: '尺码不合适或商品有质量问题时可以换货，同一订单同一商品最多换货两次。换货需要先寄回原商品，仓库验收后发出新商品，换货运费由责任方承担。'),
    (Title: '物流查询与运单号'; Body: '订单发货后可在订单详情查看运单号和物流轨迹。物流信息超过 48 小时没有更新，可能是分拨中心积压，可联系快递公司或提交物流异常工单。'),
    (Title: '催发货与发货时效'; Body: '现货商品付款后 48 小时内发货，预售商品按详情页约定时间发货。超过承诺时间未发货，可在订单页点击催发货，系统会把工单推给仓库。'),
    (Title: '发票开具说明'; Body: '订单完成后可申请开具发票，支持电子普通发票和增值税专用发票。发票内容为商品明细，开票金额不含优惠券抵扣部分。'),
    (Title: '电子发票下载'; Body: '电子发票开具后会发送到订单绑定的邮箱，也可以在订单详情页下载 PDF。电子发票与纸质发票具有同等效力，可用于报销。'),
    (Title: '发票抬头与税号'; Body: '发票抬头可以填写个人或企业名称，企业抬头必须同时填写纳税人识别号。抬头填写错误可在开票后 30 天内申请重开，跨月重开需要作废原发票。'),
    (Title: '优惠券使用方法'; Body: '优惠券在结算页选择使用，每笔订单限用一张，不能与其他券叠加。满减券需要订单金额达到门槛，券的有效期和适用品类以券面说明为准。'),
    (Title: '满减活动规则'; Body: '满减活动按商品实付金额计算，跨店满减按店铺分别计算门槛。活动商品退货后，满减优惠按比例退回，可能导致剩余订单不再满足门槛。'),
    (Title: '账号登录异常'; Body: '账号登录失败常见原因：密码错误、账号被临时锁定、异地登录触发风控。连续输错密码 5 次会锁定 30 分钟，可稍后重试或走找回密码流程。'),
    (Title: '忘记密码找回'; Body: '忘记密码可通过绑定手机号或邮箱找回：输入账号、获取验证码、设置新密码。手机号已停用时需要提交身份验证工单，人工审核后重置。'),
    (Title: '更换绑定手机号'; Body: '更换绑定手机号需要原手机号接收验证码；原号码不可用时提交实名信息与手持证件照片，审核通过后由客服协助更换。'),
    (Title: '会员权益说明'; Body: '会员享有的权益包括专属折扣、免运费券、优先客服和生日礼包。权益按自然月发放，未使用的券在月底失效，会员等级按成长值计算。'),
    (Title: '保修政策'; Body: '电子产品整机保修一年，主要部件保修两年，保修期自签收日起算。人为损坏、进水和私自拆修不在保修范围内，保修需要提供订单号。'),
    (Title: '维修点预约'; Body: '保修期内可在服务页预约就近维修点，也可以申请寄修。寄修需要填写故障描述，维修完成后回寄，往返运费在保修范围内由厂商承担。'),
    (Title: '上门安装服务'; Body: '大家电支持上门安装，安装服务在下单时勾选，安装师傅会提前电话预约时间。安装包含拆箱、定位、接管和调试，额外辅材另行收费。'),
    (Title: '配送范围与时效'; Body: '配送范围覆盖大部分城市主城区，偏远地区可能加收运费或延长时效。次日达仅限指定仓库覆盖区域，大件商品走专线物流。'),
    (Title: '支付方式'; Body: '支持微信、支付宝、银行卡和花呗支付。企业采购可对公转账，对公订单需要提供开票信息与采购合同。'),
    (Title: '分期付款与利息'; Body: '分期付款支持 3 期、6 期、12 期，部分商品免息。分期利息按银行费率计算，提前还款可能收取剩余手续费，具体以支付页面展示为准。'),
    (Title: '客服电话与在线客服'; Body: '客服电话 400 800 1234，服务时间每天 9 点到 21 点。在线客服在应用内会话窗口，复杂问题会转接专员并生成工单号。'),
    (Title: '投诉与建议'; Body: '对服务不满意可在订单页提交投诉，投诉会在 24 小时内响应。涉及配送、安装、售后的投诉按责任部门分派，处理结果以短信通知。'),
    (Title: '礼品卡使用'; Body: '礼品卡可在结算页抵扣，支持多张叠加，不找零。礼品卡余额可在卡券页查询，过期后余额失效，不能提现。'),
    (Title: '收货地址修改'; Body: '订单未发货前可以修改收货地址，在订单详情页自助修改一次。已发货订单只能联系快递公司改地址，可能产生改址费用。'),
    (Title: '预售规则'; Body: '预售商品需要先付定金，尾款在约定时间支付，定金一般不可退。预售发货时间以详情页为准，逾期未付尾款订单自动关闭。'),
    (Title: '保价服务'; Body: '保价服务在商品降价时补差价，需要在签收后 7 天内申请，提供降价截图。保价不适用于限时秒杀、赠品和已使用优惠券的订单。'),
    (Title: '评价晒单'; Body: '确认收货后可以评价晒单，晒单审核通过后发放积分。评价内容需真实，含违禁词或广告的评价会被隐藏。'),
    (Title: '积分兑换'; Body: '积分可在积分商城兑换优惠券和礼品，100 积分抵 1 元。积分有效期为一年，退货订单会扣回已发放的积分。'),
    (Title: '学生认证'; Body: '学生认证需要提交学信网信息或学生证照片，认证后享受学生价。认证每年复核一次，毕业或信息变更后权益失效。'),
    (Title: '企业采购'; Body: '企业采购支持批量下单、对公转账和专票。采购需要提供营业执照与开票资料，大额订单可申请账期，由客户经理跟进。'),
    (Title: '海外购与清关'; Body: '海外购商品由保税仓或海外直邮发出，需要提供身份证信息用于清关。清关时间通常 3 到 7 天，税费按海关规定由消费者承担。'),
    (Title: '以旧换新'; Body: '以旧换新支持手机、家电等品类，旧机估价在提交后 48 小时内有效。旧机回收与新机下单绑定，回收款直接抵扣新机货款。'),
    (Title: '运费险理赔'; Body: '运费险在退货时赔付退货运费，赔付金额按投保时约定的标准，通常 10 到 15 元。理赔在仓库确认收货后自动发起，无需单独申请。'),
    (Title: '拒收包裹处理'; Body: '包裹可以拒收，拒收后物流会退回仓库，退款在仓库验收后发起。生鲜商品拒收可能产生损耗费用，定制商品拒收不支持退款。'),
    (Title: '验货与签收'; Body: '签收前可以开箱验货，发现破损可当场拒收并拍照留证。已签收后发现破损，需要在 48 小时内提交破损工单并上传照片。'),
    (Title: '丢件处理'; Body: '物流显示签收但未收到，或运输中途丢失，可提交丢件工单。丢件核实后重新发货或全额退款，理赔时限为发货后 30 天内。'),
    (Title: '破损赔付'; Body: '商品运输破损需要提供外包装与商品照片，审核通过后按破损程度赔付或重发。破损赔付不包含使用不当造成的损坏。'),
    (Title: '银行卡退款进度'; Body: '银行卡退款由银行处理，到账时间取决于发卡行，通常 1 到 3 个工作日。退款单号可在退款详情查看，用于向银行查询。'),
    (Title: '加急配送'; Body: '加急配送在部分城市可用，下单时选择加急并支付加急费。加急订单优先出库，配送时效缩短到当日或次日。'),
    (Title: '修改订单信息'; Body: '订单未发货前可以修改商品规格、收货信息和发票信息。已发货订单不支持修改商品，只能走退货重拍流程。')
  );

  { The twelve queries, written the way a customer writes them: spoken words,
    missing canonical terms, and for one of them a full width space to prove the
    normaliser runs before anything else. }
  QUERIES: array[0..QUERY_COUNT - 1] of string = (
    '我刚退的钱啥时候能回到卡里',
    '包裹到哪了　快递不动了',
    '发票能开公司抬头吗',
    '登不上账号 密码忘了',
    '这个能不能换个新的',
    '东西坏了 保修多久',
    '优惠券怎么用啊',
    '想改收货地址',
    '发货太慢了 帮我催一下',
    '分期可以吗 利息多少',
    '退货运费谁出',
    '包裹破了 怎么赔'
  );

  { Expected article per query, by index into FAQ. }
  EXPECTED: array[0..QUERY_COUNT - 1] of Integer = (0, 3, 7, 11, 2, 14, 8, 23, 4, 19, 32, 36);

  { Spoken form -> canonical form.  The walk takes the longest key that starts at
    each position, so "退的钱" wins over "钱" and "快递不动" over "快递". }
  PHRASES: array[0..25] of array[0..1] of string = (
    ('退的钱', '退款'), ('钱啥时候', '退款 到账时间'), ('回到卡里', '银行卡'),
    ('快递不动', '物流 停滞'), ('快递', '物流'), ('包裹到哪', '物流 查询'),
    ('开公司抬头', '发票 抬头 企业'), ('公司抬头', '发票 抬头 企业'),
    ('登不上', '登录 失败'), ('密码忘了', '忘记密码'), ('换个新的', '换货'),
    ('坏了', '保修'), ('保修多久', '保修 期限'), ('怎么用', '使用'),
    ('优惠券怎么用', '优惠券 使用'), ('改收货地址', '收货地址 修改'),
    ('发货太慢', '催发货'), ('催一下', '催发货'), ('分期可以吗', '分期付款'),
    ('利息多少', '利息'), ('运费谁出', '运费险'), ('包裹破了', '破损 赔付'),
    ('怎么赔', '赔付'), ('东西', '商品'), ('卡里', '银行卡'), ('能开', '开具')
  );

  { Canonical term -> extra terms the FAQ bodies actually use.  Appending them
    widens the query vector without changing its meaning. }
  SYNONYMS: array[0..10] of array[0..1] of string = (
    ('退款', '到账'), ('物流', '运单号'), ('发票', '税号'),
    ('登录', '账号'), ('换货', '退货'), ('保修', '维修'),
    ('收货地址', '地址'), ('催发货', '发货'),
    ('分期付款', '分期'), ('运费险', '退货运费'), ('破损', '赔付')
  );

{ ------------------------------------------------------------------------- }
{ encoding bridges                                                           }
{ ------------------------------------------------------------------------- }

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

{ Byte length of the UTF-8 character starting at I (1 based). }
function StepAt_(const S: string; const I: Integer): Integer;
var
  Lead: Integer;
begin
  Result := 1;
  if (I < 1) or (I > Length(S)) then
      Exit;
  Lead := Ord(S[I]);
  if Lead < $80 then
      Result := 1
  else if (Lead and $E0) = $C0 then
      Result := 2
  else if (Lead and $F0) = $E0 then
      Result := 3
  else if (Lead and $F8) = $F0 then
      Result := 4;
  if I + Result - 1 > Length(S) then
      Result := Length(S) - I + 1;
end;

function TRewriteCore.DocText_(const Idx: Integer): string;
begin
  Result := FAQ[Idx].Title + '。' + FAQ[Idx].Body;
end;

constructor TRewriteCore.Create;
begin
  inherited Create;
  FPipeline := TNLP_Pipeline.Create;
  FIndex := TNLP_SearchIndex.Create(FPipeline.Tokenizer, False);
  FNorm := TNLP_Normalizer.Create;
  FNorm.Reset_;
  FReady := False;
  FInitReport := '';
  FEvalDone := False;
  FBeforeRecall := 0;
  FAfterRecall := 0;
  FMrrBefore := 0;
  FMrrAfter := 0;
  FImproved := 0;
  FUnchanged := 0;
  FWorsened := 0;
  FExpandCount := 0;
  FMs := 0;
end;

destructor TRewriteCore.Destroy;
begin
  FreeAndNil(FNorm);
  FreeAndNil(FIndex);
  FreeAndNil(FPipeline);
  inherited Destroy;
end;

function TRewriteCore.Prepare_(out Report_: string): Boolean;
var
  I: Integer;
begin
  Report_ := '';
  Result := False;
  FIndex.Clear_;
  for I := 0 to FAQ_COUNT - 1 do
      FIndex.Add_(DocText_(I));
  if FIndex.DocCount_ <> FAQ_COUNT then
    begin
      Report_ := Format('doc build mismatch: %d of %d', [FIndex.DocCount_, FAQ_COUNT]);
      Exit;
    end;
  if FIndex.Fit_ <> FAQ_COUNT then
    begin
      Report_ := Format('fit mismatch: %d terms, %d vector errors',
        [FIndex.TermCount_, FIndex.VectorErrors_]);
      Exit;
    end;
  FReady := True;
  FInitReport := Format('%d articles, %d weighted terms, %d vector errors',
    [FIndex.DocCount_, FIndex.TermCount_, FIndex.VectorErrors_]);
  Report_ := FInitReport;
  Result := True;
end;

function TRewriteCore.Ready_: Boolean;
begin
  Result := FReady and (FIndex <> nil) and FIndex.Fitted_;
end;

function TRewriteCore.DocCount_: Integer;
begin
  Result := FIndex.DocCount_;
end;

function TRewriteCore.QueryCount_: Integer;
begin
  Result := QUERY_COUNT;
end;

function TRewriteCore.TermCount_: Integer;
begin
  if FIndex = nil then
      Result := 0
  else
      Result := FIndex.TermCount_;
end;

function TRewriteCore.VectorErrors_: Integer;
begin
  if FIndex = nil then
      Result := 0
  else
      Result := FIndex.VectorErrors_;
end;

function TRewriteCore.QueryText_(const Idx: Integer): string;
begin
  Result := QUERIES[Idx];
end;

function TRewriteCore.ExpectedDoc_(const Idx: Integer): Integer;
begin
  Result := EXPECTED[Idx];
end;

function TRewriteCore.ExpectedTitle_(const Idx: Integer): string;
begin
  Result := FAQ[EXPECTED[Idx]].Title;
end;

function TRewriteCore.DocTitle_(const Idx: Integer): string;
begin
  Result := FAQ[Idx].Title;
end;

function TRewriteCore.DocBody_(const Idx: Integer): string;
begin
  Result := FAQ[Idx].Body;
end;

{ Position of an exact term, or -1.  TStringList.IndexOf cannot be used here: it
  compares through AnsiCompareStr / AnsiCompareText, and on this FPC 3.2.2 /
  Windows build those aborted this desk with EOSError 6 ("invalid handle") as
  soon as the widgetset was up - on most runs, but not all, which is why it first
  looked like a random crash (see --localeinfo for the measurement).  Plain byte
  equality is also what the term list means: the terms are canonical dictionary
  entries, not user text. }
function TermIndex_(const Terms: TStringList; const S: string): Integer;
var
  I: Integer;
begin
  Result := -1;
  for I := 0 to Terms.Count - 1 do
    if Terms[I] = S then
      begin
        Result := I;
        Exit;
      end;
end;

{ One entry of the phrase table may hold several canonical terms ("退款
  到账时间"), separated by spaces; they are added one by one. }
procedure AddWords_(const Text_: string; const Terms: TStringList);

  { Byte comparison, the shape that does not abort. }
  procedure AddOne_(const Word_: string);
  begin
    if (Word_ <> '') and (TermIndex_(Terms, Word_) < 0) then
        Terms.Add(Word_);
  end;

var
  I, Start: Integer;
begin
  Start := 1;
  for I := 1 to Length(Text_) + 1 do
    if (I > Length(Text_)) or (Text_[I] = ' ') then
      begin
        AddOne_(Copy(Text_, Start, I - Start));
        Start := I + 1;
      end;
end;

function TRewriteCore.JoinTerms_(const Terms: TStringList): string;
var
  I: Integer;
begin
  Result := '';
  for I := 0 to Terms.Count - 1 do
    if I = 0 then
        Result := Terms[I]
    else
        Result := Result + ' · ' + Terms[I];
end;

{ The phrase stage is a longest-match dictionary pass, not a chain of string
  replacements: replacing "快递" inside "快递不动" would leave "物流不动" and then
  "物流 停滞" mangled around it.  Walking the sentence and taking the longest key
  that starts at each position keeps the term list clean, and every matched key
  contributes the canonical terms the FAQ bodies actually use. }
function TRewriteCore.CanonTerms_(const Text_: string): TStringList;
var
  I, P, BestLen, BestIdx: Integer;
  Key: string;
begin
  Result := TStringList.Create;
  { Case sensitive, and every lookup goes through TermIndex_ below.  Measured on
    this machine (see --localeinfo): AnsiCompareText over these UTF-8 terms
    aborts with EOSError 6 ("invalid handle") in most runs but succeeds in
    others - the comparison itself is the flaky part, and it is what a case
    insensitive TStringList calls from IndexOf.  Byte equality cannot abort and
    is what a list of canonical terms means anyway. }
  Result.CaseSensitive := True;
  P := 1;
  while P <= Length(Text_) do
    begin
      BestLen := 0;
      BestIdx := -1;
      for I := 0 to High(PHRASES) do
        begin
          Key := PHRASES[I][0];
          { Byte length of the key is a whole number of characters, so both the
            bounds test and the copy stay on character boundaries. }
          if (Length(Key) > BestLen) and (P + Length(Key) - 1 <= Length(Text_))
             and (Copy(Text_, P, Length(Key)) = Key) then
            begin
              BestLen := Length(Key);
              BestIdx := I;
            end;
        end;
      if BestIdx < 0 then
          Inc(P, StepAt_(Text_, P))
      else
        begin
          AddWords_(PHRASES[BestIdx][1], Result);
          Inc(P, BestLen);
        end;
    end;
end;

{ Synonyms are keyed by canonical term and appended once, only when the term is
  present and the synonym is not.  Matching a synonym key as a substring would
  let "退货" ride on "退款", which is a different article. }
function TRewriteCore.ExpandTerms_(const Terms: TStringList): Integer;
var
  I, J: Integer;
begin
  Result := 0;
  for I := 0 to High(SYNONYMS) do
    if TermIndex_(Terms, SYNONYMS[I][0]) >= 0 then
      begin
        J := TermIndex_(Terms, SYNONYMS[I][1]);
        if J < 0 then
          begin
            Terms.Add(SYNONYMS[I][1]);
            Inc(Result);
          end;
      end;
end;

function TRewriteCore.Rewrite_(const Idx: Integer): TRewriteStage;
var
  Terms: TStringList;
begin
  Result.Original := QUERIES[Idx];
  GStage := 'norm ' + IntToStr(Idx);
  Result.Norm := Utf8Of_(FNorm.Normalize_(WideOf_(QUERIES[Idx])));
  GStage := 'canon ' + IntToStr(Idx);
  Terms := CanonTerms_(Result.Norm);
  try
    Result.TermCount := Terms.Count;
    Result.Phrase := JoinTerms_(Terms);
    GStage := 'expand ' + IntToStr(Idx);
    Result.TermsAdded := ExpandTerms_(Terms);
    Result.Expanded := JoinTerms_(Terms);
  finally
    Terms.Free;
  end;
  { A sentence with no table hit keeps the normalised text, so the comparison
    still runs; the chain will show an empty term list instead of nonsense. }
  if Result.Phrase = '' then
    begin
      Result.Phrase := Result.Norm;
      Result.Expanded := Result.Norm;
      Result.TermsAdded := 0;
    end;
end;

function TRewriteCore.TopHits_(const Text_: string): THits;
var
  Raw: TNLP_SearchHits;
  I: Integer;
begin
  Raw := FIndex.Search_(Text_, TOP_N);
  SetLength(Result, Length(Raw));
  for I := 0 to Length(Raw) - 1 do
    begin
      Result[I].DocID := Raw[I].DocID;
      Result[I].Score := Raw[I].Score;
    end;
end;

function TRewriteCore.RankOf_(const Hits: THits; const DocID: Integer;
  out Score: Double): Integer;
var
  I: Integer;
begin
  Result := 0;
  Score := 0;
  for I := 0 to Length(Hits) - 1 do
    if Hits[I].DocID = DocID then
      begin
        Result := I + 1;
        Score := Hits[I].Score;
        Exit;
      end;
end;

procedure TRewriteCore.Evaluate_;
var
  I, RB, RA: Integer;
  T64: QWord;
  Work: TRewriteStage;
begin
  if not Ready_ then
    begin
      FInitReport := 'index not ready';
      Exit;
    end;

  T64 := GetTickCount64;
  FBeforeRecall := 0;
  FAfterRecall := 0;
  FImproved := 0;
  FUnchanged := 0;
  FWorsened := 0;
  FExpandCount := 0;
  FMrrBefore := 0;
  FMrrAfter := 0;

  for I := 0 to QUERY_COUNT - 1 do
    begin
      GStage := 'rewrite ' + IntToStr(I);
      Work := Rewrite_(I);
      FResults[I].Stage := Work;
      if Work.TermsAdded > 0 then
          Inc(FExpandCount);
      GStage := 'hits before ' + IntToStr(I);
      FResults[I].Before := TopHits_(Work.Original);
      GStage := 'hits after ' + IntToStr(I);
      FResults[I].After := TopHits_(Work.Expanded);
      GStage := 'rank ' + IntToStr(I);
      FResults[I].RankBefore := RankOf_(FResults[I].Before, EXPECTED[I],
        FResults[I].ScoreBefore);
      FResults[I].RankAfter := RankOf_(FResults[I].After, EXPECTED[I],
        FResults[I].ScoreAfter);
      if FResults[I].RankBefore > 0 then
          Inc(FBeforeRecall);
      if FResults[I].RankAfter > 0 then
          Inc(FAfterRecall);
      if FResults[I].RankBefore > 0 then
          FMrrBefore := FMrrBefore + 1 / FResults[I].RankBefore;
      if FResults[I].RankAfter > 0 then
          FMrrAfter := FMrrAfter + 1 / FResults[I].RankAfter;
      { Rank 0 means "not in the top three".  Both sides are mapped to 4 before
        comparing, so an article that fell out of the list is never counted as an
        improvement just because 0 < 3. }
      RB := FResults[I].RankBefore;
      if RB = 0 then
          RB := 4;
      RA := FResults[I].RankAfter;
      if RA = 0 then
          RA := 4;
      if RA < RB then
          Inc(FImproved)
      else if RA = RB then
          Inc(FUnchanged)
      else
          Inc(FWorsened);
    end;

  FMrrBefore := FMrrBefore / QUERY_COUNT;
  FMrrAfter := FMrrAfter / QUERY_COUNT;
  FMs := Integer(GetTickCount64 - T64);
  FEvalDone := True;
end;

function TRewriteCore.Result_(const Idx: Integer): TQueryResult;
begin
  Result := FResults[Idx];
end;

function TRewriteCore.Stage_(const Idx: Integer): TRewriteStage;
begin
  Result := FResults[Idx].Stage;
end;

function TRewriteCore.SummaryLine_: string;
begin
  { recall@3 = how many queries put the expected article in the top 3; MRR = mean
    reciprocal rank, 1.0 = always first; expanded = queries that got extra words. }
  Result := Format('召回@3：%d/%d → %d/%d　｜　MRR（期望文章名次倒数，1.0 最好）：%.3f → %.3f　｜　改进 %d · 持平 %d · 变差 %d　｜　扩写 %d 条 · 用时 %d ms',
    [FBeforeRecall, QUERY_COUNT, FAfterRecall, QUERY_COUNT,
     FMrrBefore, FMrrAfter, FImproved, FUnchanged, FWorsened, FExpandCount, FMs]);
end;

function TRewriteCore.WriteCsv_(const FileName: string; out Rows_: Integer): Boolean;
var
  L: TStringList;
  I: Integer;
  Row: TRewriteStage;
  Header, Body: string;
  Line_: string;

  function QCell_(const S: string): string;
  begin
    { A CSV cell with a comma, a quote or a newline has to be quoted, and inner
      quotes doubled. }
    Result := S;
    if (Pos(',', S) > 0) or (Pos('"', S) > 0) or (Pos(#10, S) > 0) or (Pos(#13, S) > 0) then
        Result := '"' + StringReplace(S, '"', '""', [rfReplaceAll]) + '"';
  end;

begin
  Result := False;
  Rows_ := 0;
  if not FEvalDone then
      Exit;
  L := TStringList.Create;
  try
    Header := 'idx,expected_id,expected_title,query,norm,phrase,expanded,' +
      'rank_before,rank_after,score_before,score_after';
    for I := 0 to QUERY_COUNT - 1 do
      begin
        Row := FResults[I].Stage;
        Line_ := Format('%d,%d,%s,%s,%s,%s,%s,%d,%d,%.4f,%.4f',
          [I, EXPECTED[I], QCell_(FAQ[EXPECTED[I]].Title), QCell_(Row.Original),
           QCell_(Row.Norm), QCell_(Row.Phrase), QCell_(Row.Expanded),
           FResults[I].RankBefore, FResults[I].RankAfter,
           FResults[I].ScoreBefore, FResults[I].ScoreAfter]);
        if I = 0 then
            Body := Line_
        else
            Body := Body + sLineBreak + Line_;
      end;
    { The break between the header row and the first data row is not optional:
      without it the file opens as one long first line and every column count a
      reader computes is wrong. }
    Header := Header + sLineBreak + Body + sLineBreak + sLineBreak + '# ' + SummaryLine_;
    L.Text := Header;
    { The string is already UTF-8; SaveToFile writes the bytes unchanged, which is
      what the Delphi build did with TEncoding.UTF8 minus the BOM. }
    L.SaveToFile(FileName);
    Rows_ := QUERY_COUNT;
    Result := True;
  finally
    L.Free;
  end;
end;

end.
