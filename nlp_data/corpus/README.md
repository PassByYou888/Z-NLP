# corpus/ 清单

数据根：`<demos>\Binary\nlp_data`。所有文本均为 UTF-8、无 BOM、CRLF，一个物理行 = 一条记录（`*.txt` 之外的目录为多文件样例集）。
本清单与 `corpus_audit.ps1` 的检查项对应：任何新增文件都必须写明格式与消费者，否则审计会在 `missing=` 一栏报出来。

## 一、标注语料（训练 / 评估）

| 文件 | 行 | 格式 | 用途 | 消费者 |
|---|---:|---|---|---|
| `train_labeled.txt` | 3200 | `pos\|neg<TAB>text` | 情感二分类训练集，pos 1600 / neg 1600，句子 8–600 字，跨类无重复 | `Z.NLP.Pipeline.pas`（快速上手示例的 `TrainFile_`）、`train_probe.dpr`、`build_sentiment.dpr` |
| `sentiment_pos.txt` | 2000 | 纯文本，一行一句 | 原始正评样本（含少量重复），供取样类 demo 用 | `quickstart.pas`、`probe_sent.pas`、506 简报台取样、589 打包 |
| `sentiment_neg.txt` | 2000 | 纯文本，一行一句 | 原始负评样本；**已知 252 行重复**，保留原样以免改掉 506/589 的取样条数 | 同上 |
| `clean_sentiment_pos.txt` | 1600 | 纯文本，一行一句 | 清洗后的正评，`train_labeled.txt` 的来源 | `quickstart.pas`、`probe_newword.pas` |
| `clean_sentiment_neg.txt` | 1600 | 纯文本，一行一句 | 清洗后的负评，`train_labeled.txt` 的来源 | 同上 |
| `eval_sentiment.txt` | 90 | `label\|aspect\|text` | 情感 dev 集，pos/neu/neg 各 30，覆盖质量/物流/客服/价格/包装/售后 | `nlp_lex_audit.dpr`、`nlp_xplat.pas`、`build_lex_ext.ps1` |
| `eval_sentiment_holdout.txt` | 75 | `label\|aspect\|text` | 情感留出集，各 25，与 dev 句句不重，调词时不得参考 | 同上 |
| `eval_domain.txt` | 45 | `TAG\|text` | 领域 top1 评估，9 个标签各 5 句；`TAG` 必须与 `domain_ext.txt` 大写标签一致 | 同上 |

`label` 只认 `pos` / `neg`，其余一律按 neutral 处理；分列符是 `|` 不是 TAB——`nlp_lex_audit` 的 `Nth_` 按 `|` 切。

## 二、任务样例

| 文件 | 行 | 用途 | 消费者 |
|---|---:|---|---|
| `inquiry_lines.txt` | 111 | 客服工单原句，工单分诊/抽取 | 504 分诊台、507 工单台 |
| `manuscript.txt` | 38 | 带引注的稿件，引注核查 | 534 引注核查台 |
| `policy_old.txt` / `policy_new.txt` | 24 / 25 | 政策新旧版本，逐条差异 | 532 政策差异台 |
| `jd.txt` / `resumes.txt` | 7 / 12 | 招聘 JD 与简历，匹配打分 | 530 简历匹配台 |
| `sample_lines.txt` | 7 | 通用短句样例 | `test_corpus.pas`、`test_keyword.pas`、`packsafe_test.dpr` |
| `sample_sentences.txt` | 4 | 演示用短句 | `Z.NLP.Demo.pas` |
| `doc_tech.txt` / `doc_sport.txt` | 3 / 3 | 两篇小文档，TF-IDF 演示 | `Z.NLP.Pipeline.pas`、`Z.NLP.Demo.pas`、`probe_env.pas` |
| `idf_docs.txt` / `idf_query.txt` | 6 / 1 | IDF 计算样例文档与查询 | `test_idf.pas`、`test_keyword_idf.pas` |
| `domain_query.txt` | 4 | 领域分类查询句 | `test_domain.pas` |
| `sentiment_query.txt` | 2 | 情感查询句 | `Z.NLP.Pipeline.pas` |

## 三、多文件样例目录

| 目录 | 文件 | 用途 | 消费者 |
|---|---|---|---|
| `contract_demo/` | `HT-2026-001..008.txt` | 合同抽取，每份 10–13 行，首部 `key: value` | 531 合同审阅台 |
| `crossdoc_demo/` | `DOC-01..06.txt` | 跨文档事实一致性 | 533 跨文档台 |
| `policy_demo/` | `policy_old.txt`、`policy_new.txt` | 政策修订样例（与根目录同名文件内容一致） | 532 政策差异台 |
| `resume_demo/` | `jd.txt`、`resumes.txt` | 招聘 JD 与简历（同上，为目录式加载） | 530 简历匹配台 |
| `citation_demo/` | `manuscript.txt` | 引注样例 | 534 引注核查台 |

## 四、行业语料层（`industry/`）

目标：让语料库不只覆盖"通用电商评论"，而是按行业/场景各有一份可训练、可评估的句子池。
来源全部是公开数据：THUCNews 10 类新闻子集、ChnSentiCorp 酒店评论、online_shopping_10_cats 商品评论、
waimai_10k 外卖评论、Chinese-medical-dialogue-data 内科问答、LawRefBook/Laws 法规全文（1741 个文件、42.3 MB）。

| 文件 / 目录 | 行 | 格式 | 用途 | 消费者 |
|---|---:|---|---|---|
| `industry/<TAG>.txt` | 合计 311,948 | 一行一句，10–300 字，含 CJK，跨标签全局去重 | 每个行业标签的干净句子池，尾部 10% 为 holdout | `industry_probe.dpr`、`mine_industry_terms.py` |
| `industry/SUMMARY.txt` | 33 | `tag<TAB>kept<TAB>holdout<TAB>eval<TAB>sources` | 标签清单与来源 | `industry_probe.dpr`（行数必须等于标签数） |
| `industry/summary.json` | — | JSON | 同上，供脚本读 | `build_industry_corpus.py` |
| `industry_labeled.txt` | 46,093 | `TAG<TAB>text` | 每标签 ≤1500 句的均衡标注集，可做行业分类训练 | `industry_probe.dpr`、分类实验 |
| `eval_domain_industry.txt` | 990 | `TAG\|text` | 每标签 30 句 holdout，永不出现在训练文件里 | `nlp_lex_audit.dpr -industry` |
| `eval_sentiment_industry.txt` | 240 | `TAG\|label\|text` | TOUR/EC 各 60 句 pos + 60 句 neg 的留出情感集 | `nlp_lex_audit.dpr -industry` |
| `train_sentiment_industry.txt` | 4,789 | `pos\|neg<TAB>text` | 酒店 + 商品评论的训练切片，已剔除上面 240 句留出句 | 情感表微调实验 |
| `industry_reviews/<TAG>_<pos\|neg>.txt` | 合计 123,685 | 一行一句 | 原始评论池（未去重、未留出），供取样类实验 | 手动取样 |

标签共 33 个：AML、AUTO、BANK、CAIJING、CONSTRUCTION、CUSTOMS、DEVICE、EC、EDU、ENERGY、ENT、ENV、FOOD、
GAME、GOV、HAZMAT、HOUSING、INSURANCE、IT、LABOR、LOGI、MEDICAL、MEDINS、NGO、PHARMA、PROPERTY、QA、REALTY、
SAFETY、SPORT、TAX、TELECOM、TOUR。其中 PROPERTY/HOUSING/AML/MEDINS 属于薄标签（249–1033 句），
是法规文件名规则能命中的上限，扩不了就如实标注，不用新闻句硬凑。

与基表旧标签的对应：`HR` 并入 `LABOR`（劳动/就业/人力资源/劳务派遣同池），`MFG` 分散在 `QA`（产品质量/标准化/计量）、
`SAFETY`（特种设备/安全生产）、`CONSTRUCTION`（建设工程）三池里——制造业监管文本本身就是这三类，硬拆会把同一部法规切碎。
`LAW` 仍是基表的"法律总类"，不再单独出语料层，法规句按业务领域落进上面这些标签。

## 五、口径

- `sentiment_pos/neg` 与 `clean_sentiment_pos/neg` 两套并存：前者是原始样本（demo 取样依赖其条数），后者是清洗后子集，`train_labeled.txt` 只从后者取句。合并两套会改变 506/589 的取样结果，未做。
- `sentiment_neg.txt` 的 252 行重复属于原始数据的真实状态，`corpus_audit.ps1` 把它记为 **warn** 而不是 fail，避免为了好看去改样本。
- 新增语料一律 UTF-8 无 BOM + CRLF：Delphi 侧的 `TStreamReader` 与 FPC 侧的 `LoadFromFile` 都按行切，混入 LF-only 会让 `Measure-Object -Line` 与程序内的行数对不上。
