# Z-NLP

> **Z 系开源项目导航**：本项目属于 Z 系开源生态。项目入口 [zpascal.net/capabilities.html?cat=voice](https://zpascal.net/capabilities.html?cat=voice) · 能力与下载总览 [zpascal.net](https://zpascal.net/) · 桌面工作台 [Z-Studio](https://zpascal.net/zstudio.html) · 开源主页 [GitHub @PassByYou888](https://github.com/PassByYou888) · 问题反馈 [Issues](https://github.com/PassByYou888/Z-NLP/issues)

> 中文版：[README.md](README.md) | English version: [README_en.md](README_en.md)

> **开发理念：以人类为中心，借助 AI 的力量。** 老张的所有项目都坚持这一原则：离开 AI 之后，人类仍然可以胜任并接手现有的开发。例如，你现在使用一个仓库的代码继续开发，可以完全脱离 AI，依靠源码、文档和常规工程流程独立完成；AI 只是加速开发的力量，不是接手项目的门槛。

> 纯 Object Pascal（Free Pascal 3.2.2 / Lazarus 4.8 实测）的**中文自然语言处理工具箱**：分词、规范化与纠错、掩码脱敏、关键词、摘要、情感、相似度、检索、朴素贝叶斯分类、新词发现，外加一套把“一段文本”读成“实体 / 字段 / 表格 / 规则”的解析套件（`Z.NLP.Parse.*`），以及 GBK 拼音 / 简繁 / 编解码支持。
>
> 仓库自带完整的 30 个中文库单元、依赖闭包（`dep\`）、**89 个 Lazarus/FPC 演示台**（`demo\`）、8 个命令行工具（`tools\`）、可直接运行的词表与语料（`nlp_data\`），不依赖任何 C 库或外部 DLL。

GitHub: <https://github.com/PassByYou888/Z-NLP> ｜ English README: [README_en.md](README_en.md) ｜ 给 AI 的精简说明: [llms.txt](llms.txt)

---

## 这个仓库有什么用

`Z-NLP` 面向“把中文文本变成可计算的结构化结果”这一类工程问题：没有大模型、没有神经网络、不需要 GPU，全部由词典 + 统计 + 规则 + 有限状态扫描完成，适合需要**离线、可嵌入、可解释、结果可复现**的桌面或服务端 Delphi / Lazarus 程序。

```mermaid
flowchart LR
    T["中文文本"] --> N["规范化与纠错"]
    N --> S["分词与停用词过滤"]
    S --> K["关键词与摘要"]
    S --> E["情感与相似度"]
    S --> B["朴素贝叶斯分类"]
    S --> P["解析套件：实体 / 字段 / 表格"]
```

### 适用场景

- **文本分析台**：中文分词、停用词过滤、关键词抽取（TF-IDF / 权重表）、抽取式摘要、句级/篇级情感打分、两段文本的余弦相似度、全文检索。
- **文本清洗与治理**：全半角 / 空白规范化、错别字纠正、敏感信息掩码（手机号、身份证、邮箱、车牌、姓名等）、去重、新词发现。
- **结构化抽取**：`Z.NLP.Parse` 提供 15 类原子实体（日期、时间、金额、百分比、数量、时长、区间、电话、证件号、单号、邮箱、URL…）的定位与规范化，表格文本转行列，字段规则与模式归纳，把工单、合同、简历、公文、报价单等读成字段表。
- **分类与标签**：朴素贝叶斯文本分类（可叠加领域词表先验）、领域/行业标签映射。
- **数据打包分发**：`Z.NLP.DataPack` 把词表/语料/演示资源打成一个带校验的 zlib 包随程序分发。
- **GBK 体系**：GBK 拼音编码转换、简繁 / 港繁转换、BigKey / BigWord 大数据词典、GBK 媒体中心词库。

### 不适合什么

- 它不是大语言模型，不做生成、问答推理或开放域对话；也不是深度学习训练框架（没有词向量训练、没有 Transformer）。
- 情感、分类、摘要的质量取决于词表与语料，仓库自带的是**演示级**数据（见 `nlp_data\` 与 `docs\upstream\`），不是为生产精度调优的行业语料库。
- 不提供法律、医疗、财务等专业结论；行业演示台只是文本抽取与规则匹配的示例。

---

## 单元地图（`src\`）

`src\` 的 30 个单元分成六组：字词基础负责把原始文本切干净、切正确；统计与模型给出关键词、摘要、情感、相似度、检索、分类与新词；语料与打包负责词表语料、类型化表、数据包与数据根路径；`Z.NLP.Parse` 解析套件把一段文本读成实体、字段、表格与规则；GBK 体系提供拼音、简繁与大数据词典。它们之间的层次关系如下图。

```mermaid
flowchart TD
    TEXT["中文文本"] --> BASE["字词基础：Normalize / Correct / Mask / Tokenizer"]
    BASE --> STAT["统计与模型：Keyword / Summary / Sentiment / Vector / Search / Extract / Bayes / NewWord"]
    BASE --> PARSE["解析套件 Z.NLP.Parse：实体 / 字段 / 表格 / 规则"]
    STAT --> PIPE["一站式门面 Z.NLP.Pipeline"]
    PARSE --> PIPE
    DATA["语料与打包：Corpus / Tables / DataPack / Env"] --> PIPE
    GBK["GBK 体系：拼音 / 简繁 / 大词典 / 媒体词库"] --> BASE
```

**字词基础**：`Z.NLP.Tokenizer.pas` 负责中文分词（词典 + 统计 + 新词回退）；`Z.NLP.Normalize.pas` 负责文本规范化（全半角、空白、不可见字符、统一写法）；`Z.NLP.Correct.pas` 负责错别字与混淆字纠正（带上下文约束）；`Z.NLP.Mask.pas` 负责敏感信息掩码（手机号、证件号、邮箱、车牌等）。

**统计与模型**：`Z.NLP.Bayes.pas` 是朴素贝叶斯文本分类；`Z.NLP.Vector.pas` 是稀疏词项向量与相似度计算；`Z.NLP.Keyword.pas` 做关键词抽取（TF-IDF / 权重表）；`Z.NLP.Sentiment.pas` 做词典驱动的情感打分与极性判定；`Z.NLP.Summary.pas` 做句子级抽取式摘要；`Z.NLP.Search.pas` 做精确文本检索；`Z.NLP.Extract.pas` 从自由文本抽取结构化字段（关键词、摘要、分类辅助）；`Z.NLP.NewWord.pas` 用两类统计量发现候选新词。

**语料与打包**：`Z.NLP.Corpus.pas` 负责语料与词表读写；`Z.NLP.Tables.pas` 是类型化表容器（全程不用 Variant）；`Z.NLP.DataPack.pas` 是带表头与校验的 zlib 数据包（词表/语料/资源的单文件分发）；`Z.NLP.Env.pas` 负责数据根解析，从 exe 或工作目录向上搜索 `nlp_data\`（`NLP_DataRoot_`、`NLP_SetDataRoot_`、`NLP_DataPath_` 等）；`Z.NLP.Pipeline.pas` 是一站式门面 `TNLP_Pipeline`（分词→关键词→情感→相似→分类）与 `NLP_Pipeline_SelfTest_`。

**解析套件 `Z.NLP.Parse`**：`Z.NLP.Parse.pas` 是套件门面（只 `uses Z.NLP.Parse` 即可）；`Z.NLP.Parse.Core.pas` 提供共享类型与语言知识（楼层）；`Z.NLP.Parse.Atom.pas` 是位置锚定的 15 类原子扫描器（中英文）；`Z.NLP.Parse.Match.pas` 做词元感知的候选、地名词典、校验与重叠消解；`Z.NLP.Parse.Pattern.pas` 是一种小型声明式模式语言；`Z.NLP.Parse.Schema.pas` 按“每字段一条规则”抽取具名字段；`Z.NLP.Parse.Table.pas` 把粘贴的表格文本转成行列；`Z.NLP.Parse.Induce.pas` 从少量正反示例归纳规则与模式。一段自由文本进入解析套件后可以同时走四条路径，最后汇成字段与规则：

```mermaid
flowchart LR
    T["自由文本"] --> A["原子扫描：15 类实体"]
    T --> S["字段模式：每字段一条规则"]
    T --> G["表格文本：转行列"]
    T --> E["正反示例：归纳规则"]
    A --> M["候选匹配与重叠消解"]
    S --> M
    M --> OUT["实体 / 字段 / 表格 / 规则"]
    G --> OUT
    E --> OUT
```

**GBK 体系**：`Z.GBK.pas`、`Z.FastGBK.pas`、`Z.GBKBig.pas`、`Z.GBKVec.pas`、`Z.GBKMediaCenter.pas` 共同提供 GBK 拼音编码、简繁/港繁转换、BigKey/BigWord 大词典、GBK 向量查询与 GBK 媒体词库。

更详细的单元设计与数据结构见 `docs\upstream\NLP_README.md`、`docs\upstream\Z.NLP.DataPack.md`、`docs\upstream\Z.NLP.Parse.md`。

---

## 最小使用方式

把 `src\` 与 `dep\` 加入单元搜索路径（FPC：`-Fu<仓库>\src -Fu<仓库>\dep -Fi<仓库>\src -Fi<仓库>\dep`；Lazarus：`OtherUnitFiles`；Delphi：`-U`）。新建一个控制台程序：

```pascal
program znlp_hello;
{$MODE DELPHI}
{$CODEPAGE UTF8}
uses SysUtils, Z.Core, Z.PascalStrings, Z.UPascalStrings, Z.NLP.Pipeline;

var
  P: TNLP_Pipeline;
begin
  P := TNLP_Pipeline.Create;
  try
    if P.Init_ = 0 then Halt(1);              // 空参数 = 用 Z.NLP.Env 自动向上寻找 nlp_data\
    WriteLn('ready=', P.Ready_);
    WriteLn('tokens=', string(P.TokenizeText_('自然语言处理让中文文本变成结构化数据')));
    WriteLn('polarity=', string(P.Polarity_('这家店的服务很好，环境也不错')));
    WriteLn('score=', P.Score_('这家店的服务很好，环境也不错'));
  finally
    P.Free;
  end;
end.
```

在仓库根目录下用 FPC 3.2.2 编译并运行，本机实测输出：

```text
ready=TRUE
tokens=自然语言处理 中文 文本 结构化 数据
polarity=positive
score= 1.4213860000000000E+000
```

要点：

- `TNLP_Pipeline.Init_` 从 `nlp_data\lexicon\` 读取 `stopwords_all.txt`、`freq_all.txt`、`clean_thuocl_domain.txt`、`idf_all.txt`、`learned_sentiment.txt`（以及可选的 `*_ext.txt`），报告中的计数 0 表示该资源未加载；`Init_` 不会硬失败。也可以用 `NLP_SetDataRoot_('<workspace>')` 显式指定数据根。
- 其它能力入口：`Z.NLP.Parse`（`NLP_Take_` / `NLP_Take_All_` / `NLP_Take_Field_` / `NLP_Take_Table_`），`Z.NLP.Tables` 的类型化表，`Z.NLP.DataPack` 的打包读写，`Z.NLP.Search` 的检索，`Z.NLP.Bayes` 的训练与分类。

### 构建与演示

仓库内 `demo\pmmake.pms` 是 PascalMake（pmmake 1.1）构建脚本：`discover` 自动发现 `demo\` 下的 89 个 `.lpr`，生成/校正 `.lpi`，`output` 到 `demo\Binary\`，中间产物到 `demo\Temp\`（两者都在 `.gitignore` 里）。

```powershell
# 1) 生成/校正工程文件（缺则生成，有则校正编译选项）
pmmake demo\pmmake.pms

# 2) 并行构建全部 89 个演示台（Release，Win64）
pmmake --build-tree=demo --jobs=8 --mode=Release

# 3) 首次运行前把 GBK 字典放到 exe 旁边（与母体演示盘布局一致；_516 等演示依赖它）
xcopy /E /I /Y GBK demo\Binary\GBK

# 4) 任选一台自检：把窗口驱动一遍，写 selftest.txt / result.csv / run.log，退出码 0
demo\Binary\_501_NLP_TextLab.exe --selftest
```

- 也可以用 Lazarus 直接打开任意 `demo\_5xx_*\*.lpi` 构建，目标的 `.lpi` 里 `OtherUnitFiles` 已经是 `..;..\Common;..\..\src;..\..\dep`，不含任何绝对路径。
- `pmmake.pms` 的 `defaults.kind = auto`（按 `.lfm` 判 LCL、`.dfm` 判 VCL），`emitpaths = off` 让 `.dproj` 不带搜索路径；`scan = off`。
- 89 个演示台每个都支持 `--selftest`（驱动界面并写出检查清单）与 `--shot=<file>` / `--selftest.png` 截图（视各台实现）。

### 命令行工具

`tools\` 的 8 个 `tool_*.pas` 是上游构建词表/语料的离线工具，可直接用 FPC 编译（见 [tools\README.md](tools/README.md)），本次发布已逐一试编通过，未纳入 pmmake 门禁。

---

## 项目状态与边界

**本次发布实际做过的验证**（原始记录见 `source-data\verification\summary.md`）：

- CodeBuilder 从母体导出 616 个文件到发布树，`directives bad 0 / errors 0 / RESULT SUCCESS`，再跑一次 0 改动（幂等）。
- PascalMake 基线编译：89/89 个演示台 `build ok`，0 失败（8 并发，164.3 秒）。
- PascalUnitRewriteTool：本轮**没有改名**（人类未指定新前缀，保持 `Z.*` 原名），用空规则模型在发布树副本上跑 PRP：580 个文件字节一致，只有 `_504_TriageForm.pas` 被补写 UTF-8 BOM（3 字节）；该状态已落回发布树，随后清空产物**二次全量重建 89/89 通过**（137.6 秒）。
- 用本仓库编译出的 exe 跑了 9 台代表性的 `--selftest`：`_501` 17/17、`_502` 11/11、`_516` 16/16、`_531` 63/63、`_540` 89/89、`_583` 92/92、`_586` 100/100、`_589` 72/72 全部 PASS；`_530` 为 56/57（见下）。合计 517 项检查，516 项通过。
- `tools\` 8 个工具 FPC 试编 8/8 通过。

**已知边界与问题**（如实列出）：

- `_530_NLP_ResumeDesk --selftest` 在干净仓库里是 56/57：唯一失败项 `source.file` 是演示自检把默认语料文件名硬编码断言为 exe 旁的 `_530_NLP_ResumeDesk_resumes.txt`；而演示的 `LoadDefault` 在没有 exe 旁文件时会按设计回退到 `nlp_data\corpus\resume_demo\resumes.txt`（本次即如此），候选 12 条、8 列、排序等 56 项全部通过。这是演示断言只适配了母体二进制盘的布局，不是库或数据缺失；本次没有改动演示源码。
- `_516_NLP_SentimentDesk` 等演示需要 `GBK\CharDict.BuildIn` 在 exe 旁边才能拿满词典分词；仓库根 `GBK\` 复制到 `demo\Binary\GBK\` 后 16/16 通过（未复制时 15/16，并打印 WARN）。
- 只在 **Windows x64 + FPC 3.2.2 + Lazarus 4.8** 实测；Delphi（Win32/Win64）、Linux、macOS 未实测。`.lpi` 由 pmmake 生成，未提供 `.dproj`。
- 母体 Delphi VCL 演示盘（`<demos>\NLP_Demo`，89 台）**没有**收进本仓库，本仓库只有 Lazarus/FPC 版 89 台（`demo\`）。
- 母体 `nlp_data\raw\`（约 506 MB 原始下载语料）、`Dict\`（约 295 MB 大词典）、`*.OXC` 预编译包没有收进仓库；`nlp_data\` 只带词表与演示语料。
- `Z.NLP.Parse.*` 在母体交接文档里有自己的兼容性/边界记录（见 `docs\upstream\NLP_HANDOVER.md`、`docs\upstream\Z.NLP.Parse.md`）；本次 8 个 Parse 演示台的编译与 583/586 的自检通过，不等于对任意文本的完备性保证。
- `demo\screenshots\` 的 9 张图来自本次发布的 exe 实跑：PNG 由演示自检写出，再用 Z 系 MemoryRaster 光栅库（`<temp>\png2jpg\png2jpg.exe`，质量 85）转为 JPG 后入库；UI 文字图 JPG 体积（合计约 1.6 MB）反而大于原 PNG（约 0.57 MB），属于预期现象。

---

## 算法、著作权、专利与许可说明

- `Z.NLP.*` 与 `Z.GBK*` / `Z.FastGBK` 单元为本项目原创实现；所用算法（TF-IDF、朴素贝叶斯、余弦相似度、句子打分等）均为公开的统计/规则方法，不涉及专利池。
- `dep\` 中的第三方来源登记见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)：`Z.Delphi.JsonDataObjects.pas`（JsonDataObjects，MIT）、`Z.Cipher.imp_TBlowfish.inc`（mbed TLS Blowfish，Apache-2.0 移植）、`Z.Cipher.imp_TSerpent.inc`（Serpent 参考实现移植）、`Z.AES.pas`（基于 EldoS / Alexander Ionov 原作的优化版）、`Z.MD5.pas` 汇编（基于 Peter Sawatzki / Maxim Masiutin 的公开工作）。
- 词表与语料：见上文“数据说明”与 `docs\upstream\NLP_CORPUS_LOADING_REPORT.md`；公开词表的原始许可请以各上游项目为准。

---

## 许可证

根目录 [LICENSE](LICENSE) 为 **MIT License**（仓库初始化时确定）。`dep\` 与 `nlp_data\` 中的第三方来源与数据说明见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。

---

## 依赖与仓库结构

仓库按职责分目录平铺，每个目录的内容与规模如下。

- `src\` —— 中文 NLP 与 GBK 本体：30 个 `.pas`（25 个 `Z.NLP.*`，其中含 `Z.NLP.Parse` 解析套件 8 个；另有 `Z.GBK*` 4 个与 `Z.FastGBK`）加上 `GBK.RES`、`FastGBK.RES`、`GBK.rc`、`FastGBK.rc`，共 34 个文件，约 20,608 行，2.5 MB。
- `dep\` —— 编译期最小传递闭包：Z 系基础库 40 个 `.pas`、48 个 `.inc`、2 个 `.obj`（`Z.MD5_32.obj`、`Z.MD5_64.obj`），共 90 个文件，4.8 MB；来源与分组见 [dep\README.md](dep/README.md)。
- `demo\` —— 89 个 Lazarus/FPC 演示台（`_501`–`_589`，每个含 `.lpr`、`.pas`、`.lfm`、`.lpi`）、`Common\NLPDemo.Kit.pas` 与巡检脚本、`pmmake.pms` 构建脚本、`screenshots\` 实拍截图，共 441 个源文件（含 89 个 `.lpi`），9.1 MB。
- `tools\` —— 8 个上游命令行工具 `tool_*.pas`（词表/语料构建），共 8 个文件、1,475 行，说明见 [tools\README.md](tools/README.md)。
- `nlp_data\` —— 运行数据根：`lexicon\`（18 个词表，30.8 MB，含 `freq_all.txt`、`idf_all.txt`、`clean_thuocl_*.txt`、`stopwords_all.txt`、`learned_sentiment.txt` 等）、`corpus\`（84 个语料/演示文档，54.4 MB，含 `industry\`、`contract_demo\`、`resume_demo\` 等）、`lexicon_src\`（词表来源 7 个文件），共 109 个文件，85.2 MB。
- `GBK\` —— 16 个 GBK `*.BuildIn` 字典文件（拼音、简繁、CharDict 等），4.8 MB；演示台运行时需要把它放到 exe 旁边。
- `docs\` —— 母体文档 8 份（`upstream\NLP_README.md` 等）与阅读提示 [docs\README.md](docs/README.md)，0.2 MB。
- `source-data\` —— 本次发布实际使用的 CodeBuilder 配置、PRP 空规则任务单与 `.OX2` 模型、构建与实测记录，见 [source-data\README.md](source-data/README.md)。

**编译器与平台**：本次在 Windows Server 2025 x64 上用 FPC 3.2.2 + Lazarus 4.8（`lazbuild`）实测编译全部 89 个演示台；单元代码按 Delphi 语法模式（`FPC_DELPHI_MODE`）书写，源码含 `{$IFDEF FPC}` / `MSWINDOWS` / `POSIX` 分支，但**本轮没有在 Delphi、Linux、macOS 上编译或运行**，请以实测范围为准。

**数据说明**：`nlp_data\lexicon\` 的词表由 `tools\` 的脚本把公开资源（THUOCL 词库、jieba 词典与 IDF 表、funNLP 30wdict / httpcws_dict、人名语料等，见各 `tool_*.pas` 头注释）清洗合并而成；`nlp_data\corpus\` 是项目自建或清洗的演示/自检语料。母体约 506 MB 的原始下载语料与 `Dict\` 词库没有收进本仓库；第三方来源登记见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。

---

## 技术体系构成

按项目源码文件归类：

- NLP 与中文体系（S11）
- 基础库体系（S01）

---

## 代码量统计

- 代码行（非空、非注释）：345,152 行
- 物理行：418,964 行
- 代码文件：389 个
- 语言构成：Pascal 344,293 行（99.8%）；Shell/Bat/PS 616 行（0.2%）；C# 243 行（0.1%）
- 统计口径：代码行为非空且非注释行，不统计二进制、窗体与工程描述文件。

---

## AI 重生成成本假设估算

> 说明：本仓库代码不一定是全部由 AI 生成，很多可能由人工编写；以下仅为“如果本项目全部代码由 AI 从零重新生成”的假设性估算，不代表实际发生费用。价格按 2026 年 12 月 API 标价（1 美元 ≈ 7.1 元人民币）；假设白天工作（不使用 DeepSeek 夜间空闲折扣），按统计学估算，平均每个项目会失败 3 次以上；这里按 3 次失败保守计算（1 次成功 + 3 次失败重试，共 4 次尝试），每轮尝试按源码 token 的输入 5 倍、输出 2 倍计算，不含缓存与 Batch 折扣。
>
> 所有项目都不是凭空造出来的，而是在反反复复的失败、跌倒与重试中不断尝试做出来的，这也是 AI 智能体开发项目的常态。在智能体与 AI 时代普及之前，作者经常推翻自己的设计与架构；每一次推翻都是一次进步，每一次推翻也都是从头再来。大家可以从 ZServer4D，以及从 ZNet 到 ZNetV2 等项目的演进中看到这种蛛丝马迹。

- 源码规模：约 4,169,981 tokens（按 3.34 字符/token 抽样换算）
- 假设 token 消耗：输入约 83,399,620 tokens、输出约 33,359,848 tokens
- DeepSeek（deepseek-v4-pro 白天价）：约 ¥1,651（$233）
- Claude（Claude Sonnet 5.5/5.6）：约 ¥3,553（$500）
- GPT（GPT-6.2 Sol）：约 ¥3,553（$500）

---

## 全部 Demo 界面截图

以下 9 张截图均为本仓库 `pmmake --mode=Release` 构建出的 exe 以 `--selftest` 实跑时由演示自身写出的窗口画面（PNG 转 JPG 后存入 `demo\screenshots\`）。

**1. `_501_NLP_TextLab` — 文本实验台**：打开语料库，逐篇分词、关键词、情感打分并查看正文详情，支持过滤、删除、清空/重载与 CSV 导出；自检 17/17。

![_501_NLP_TextLab](demo/screenshots/_501_NLP_TextLab_screen.jpg)

**2. `_502_NLP_ClassifyDesk` — 分类台**：用朴素贝叶斯与领域词表对文本做标签分类与得分展示；自检 11/11。

![_502_NLP_ClassifyDesk](demo/screenshots/_502_NLP_ClassifyDesk_screen.jpg)

**3. `_516_NLP_SentimentDesk` — 句级情感曲线台**：一条长评论按句打分，在中性带上下画出柱状曲线，可改中性带阈值与导出；自检 16/16（需要 exe 旁有 `GBK\`）。

![_516_NLP_SentimentDesk](demo/screenshots/_516_NLP_SentimentDesk_screen.jpg)

**4. `_530_NLP_ResumeDesk` — 简历匹配台**：一份 JD 对十二份简历，按语义余弦、必备项覆盖、加分项、年限等五个数加起来给出百分制名次；自检 56/57（见“已知边界”）。

![_530_NLP_ResumeDesk](demo/screenshots/_530_NLP_ResumeDesk_selftest.jpg)

**5. `_531_NLP_ContractDesk` — 合同条款审查台**：八份合同逐句切分，对照八类必备条款（主体、标的、价格、付款等）检查缺漏；自检 63/63。

![_531_NLP_ContractDesk](demo/screenshots/_531_NLP_ContractDesk_selftest.jpg)

**6. `_540_NLP_HazardDesk` — 安全隐患上报分级台**：一份工厂 14 个点位的 24 条班组隐患报告，分类到隐患族、按重大/较大/一般分级并给出处置意见；自检 89/89。

![_540_NLP_HazardDesk](demo/screenshots/_540_NLP_HazardDesk_selftest.jpg)

**7. `_583_NLP_ParseLab` — NLP 解析知识台**（`Z.NLP.Parse` 套件门面）：一段文本四种读法——15 类原子实体及规范化值、字段模式、表格列语义、自定义规则命中；自检 92/92。

![_583_NLP_ParseLab](demo/screenshots/_583_NLP_ParseLab_selftest.jpg)

**8. `_586_NLP_InduceDesk` — 模板归纳台**：从少量“文本 => 值”的正例和反例里学出可复用的抽取规则/模式；自检 100/100。

![_586_NLP_InduceDesk](demo/screenshots/_586_NLP_InduceDesk_selftest.jpg)

**9. `_589_NLP_PackDesk` — 数据打包自检台**：程序目录不放任何数据文件夹，六张表仍能从 exe 旁一个带表头记录的 zlib 数据包中加载；自检 72/72。

![_589_NLP_PackDesk](demo/screenshots/_589_NLP_PackDesk_selftest.jpg)

> 其余 80 台演示台的名称与自检入口见各自 `demo\_5xx_*\` 目录下的 `.lpr` 头注释；它们与本页 9 台一样由 `demo\pmmake.pms` 构建。

---

## 授权与法律风险自评清单

> 本清单为工程自评，不构成法律意见，也不构成权利无瑕疵担保；使用或分发前请阅读根 `LICENSE`、`THIRD_PARTY_NOTICES.md` 与 `LICENSES/`。

- **根许可**：MIT（见根目录 `LICENSE`）；第三方组件（如有）保留其原许可。
- **源码再分发**：保留根 `LICENSE`、版权声明、源文件头归属与第三方许可提示；修改第三方文件须保留原声明并注明修改。
- **二进制与模型分发**：随包附带本仓库的许可与第三方声明；若 Release 附件包含第三方库/模型，按上游要求附带其许可全文与归属。
- **商业/闭源分发**：可保留版权与许可声明后使用原创部分；如包含 GPL/LGPL/专有第三方文件，须先逐项核对其义务并替换或取得授权。
- **专利与标准**：如涉及编解码、算法、模型或行业标准，仓库许可不授予专利许可，商业分发前自行做 FTO/专利评估。
- **无担保**：软件按“现状”提供，不附带适销性、特定用途适用性或不侵权担保，使用风险自担。
- **结论**：如不能接受上述任一残余风险，请先替换相关组件、取得授权或停止使用/分发。

## 关于作者

老张（PassByYou888），Z 系 Object Pascal 开源库作者。仓库：<https://github.com/PassByYou888>

<!-- ZMODELS:START -->
## 可用大模型（ModelScope PassByYou888）

本项目的本地大模型由 [PassByYou888](https://www.modelscope.cn/organization/PassByYou888) 托管在 ModelScope，共 1 个适用模型；每个模型在本项目中的作用、原始发源地（上游）、许可与下载命令见 [MODELS.md](MODELS.md)，网站存档见 [zpascal.net/models.html](https://zpascal.net/models.html)。

适用模型：`bge-large-zh-v1.5-gguf`
<!-- ZMODELS:END -->
