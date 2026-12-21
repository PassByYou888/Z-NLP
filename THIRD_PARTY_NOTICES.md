# THIRD_PARTY_NOTICES — 第三方来源、版权与许可说明

本文档记录 `Z-NLP` 仓库（GitHub: `PassByYou888/Z-NLP`）中**不属于作者（老张 / PassByYou888）
完全原创**的代码、算法移植与数据资源，以及各自的版权与许可声明。

**本文档依据仓库内源码文件头声明与随仓库的母体文档整理，不是逐行代码比对结论，也不构成法律意见。**

## 0. 总体结论

- 本仓库根目录 [`LICENSE`](LICENSE) 为 **MIT License**（仓库初始化时确定，`Copyright (c) 2026 老张`）。
- 下列可核实的第三方来源（MIT、Apache-2.0、公开参考实现）与 MIT 分发兼容；它们的原始声明仍保留在各自文件头部。
- 本仓库**没有**主动引入 GPL / AGPL / 商业许可的第三方源码；如果发现遗漏，请按 README 的联系方式提出更正。

## 1. 逐项归属

### 1.1 JsonDataObjects（`dep\Z.Delphi.JsonDataObjects.pas`）

- **来源**：JsonDataObjects，作者 Andreas Hausladen。
- **许可**：MIT License，`Copyright (c) 2015-2016 Andreas Hausladen`。
- **位置**：该文件头部保留了完整的 MIT 许可全文（第 1–20 行）；Z 系只做了与 `Z.Json` 的互操作适配。

### 1.2 mbed TLS Blowfish 移植（`dep\Z.Cipher.imp_TBlowfish.inc`）

- **来源**：ARM Limited 的 mbed TLS 参考实现（`blowfish.c`）。
- **许可**：Apache-2.0（文件头注明 "Faithful Pascal port of the mbed TLS implementation (ARM Limited, Apache-2.0)"）。
- **说明**：该文件是 Blowfish 分组密码的 Pascal 移植；Apache-2.0 与 MIT 分发兼容，原版权与许可提示保留在文件头。

### 1.3 Serpent 参考实现移植（`dep\Z.Cipher.imp_TSerpent.inc`）

- **来源**：Serpent 官方参考实现（`serpent.c` / `serpentsboxes.h`，作者 Anderson、Biham、Knudsen）。
- **说明**：文件头注明 "Faithful Pascal port of the official Serpent reference implementation"；Serpent 由作者作为 AES 候选公开，参考代码按公开学术代码发布。本仓库保留该声明。

### 1.4 AES 实现（`dep\Z.AES.pas`）

- **来源**：文件头注明 "The code is based on the original work by EldoS and Alexander Ionov, and has been optimized for Pascal"。
- **说明**：AES/Rijndael 算法本身是 FIPS-197 公开标准；文件头没有附带具体许可文本，此处按原样登记来源，后续如取得明确许可文本应补充到本文件。

### 1.5 MD5 汇编版本（`dep\Z.MD5.pas`、`dep\Z.MD5_32.obj`、`dep\Z.MD5_64.obj`）

- **来源**：文件头注明汇编版本基于 Peter Sawatzki（32 位）与 Maxim Masiutin（64 位）的公开工作；非 Windows 平台使用纯 Pascal 实现。
- **说明**：MD5 算法为公开标准（RFC 1321）；汇编移植部分沿用原作者的署名。

### 1.6 Z 框架中的其它密码/压缩/哈希单元（`dep\Z.Cipher.pas` 及其 `Z.Cipher.imp_*.inc`、`Z.LZ4_Pas.pas`、`Z.Snappy_Pas.pas`、`Z.Int128.pas` 等）

- 这些文件头将其描述为本项目自己的 Pascal 实现（Rijndael/AES、RC6、Twofish、MARS、SHA-1/SHA-256/SHA-512/SHA-3、XXTEA、LBC/LQC、LZ4、Snappy 等公开算法）。除 1.2–1.5 明确标注的移植/参考来源外，未在文件头发现其它第三方版权声明。

### 1.7 GBK 码表资源（`src\GBK.RES`、`src\FastGBK.RES`、`GBK\`）

- 这些资源由同目录 `GBK.rc` / `FastGBK.rc` 打包 `GBK.BuildIn` / `FastGBK.BuildIn` 数据文件得到，是项目随库分发的 GBK/拼音/简繁转换码表资源（`*.BuildIn` 是 `THashTextEngine` 的序列化字典格式，见 `docs\upstream\NLP_README.md`）；母体文档没有记录这些码表的外部出处，本次发布未能进一步核实。

### 1.8 `nlp_data\` 语料与词表

- `nlp_data\lexicon\`、`nlp_data\corpus\`、`nlp_data\GBK` 的整理过程记录在 `docs\upstream\NLP_CORPUS_LOADING_REPORT.md`、`docs\upstream\NLP_README.md` 与 `tools\tool_*.pas` 中：它们由项目脚本清洗、构建或合成，作为演示与自检语料随仓库分发。
- `nlp_data\lexicon_src\` 是词表的可读来源文件。
- 本次发布未逐份追查每条语料的原始出处；母体 `<core-lib>\Chinese\nlp_data\raw\`（约 506 MB 的原始下载语料）**没有**收进本仓库。

### 1.9 演示程序（`demo\`）与代码生成工具配置（`source-data\`）

- `demo\_501 … _589` 共 89 个 Lazarus/FPC 演示台、`demo\Common\NLPDemo.Kit.pas`、`demo\pmmake.pms` 为作者原创；`demo\Common\SweepUi.cs`、`uicheck.ps1`、`uisweep.ps1`、`build.ps1` 是项目自用的界面巡检脚本。
- `source-data\` 中的 CodeBuilder 配置与 PascalUnitRewriteTool 任务单/模型由作者工具生成。

## 2. 工具链

- 编译使用 Free Pascal 3.2.2 / Lazarus 4.8（GPL 类许可，仅作为工具调用，未链接进本库产物）。
- CodeBuilder（SourceCodeBuilderTool）、PascalMake（pmmake）、PascalUnitRewriteTool（PascalRewriteModelCli / PRP）为作者自有工具。