# source-data —— 构建与改名原始数据源

本目录保留把 Z 系母体中文 NLP 代码整理成本仓库时实际使用的输入文件，方便审计与复现。它是**构建记录**，因此配置文件内部保留了当时的绝对路径；仓库正文（根 README、`llms.txt`、`dep\README.md`）不写绝对路径。

## 文件清单

| 文件 | 作用 |
|---|---|
| `codebuilder\Z-NLP.code_cfg` | CodeBuilder（SourceCodeBuilderTool）导出配置：9 条规则。① `<core-lib>\Chinese` 的 30 个 `.pas` + `GBK.RES`/`FastGBK.RES`/`*.rc` → `src\`（排除 `GBK.OXC`、`FastGBK.BuildIn`、`Build_GBK.bat`）；② `<core-lib>` 的 39 个闭包单元 + 48 个 `.inc` + 2 个 `.obj` → `dep\`；③ `<core-lib>\ObjectData\Z.ZDB.FilePackage_LIB.pas` → `dep\`；④ `<demos>\NLP_Demo\binary\nlp_data`（新于母体 `<core-lib>\Chinese\nlp_data`，含 18 个词表与 22 个语料文件及 industry / industry_reviews 等子目录）→ `nlp_data\`（排除 index/output）；⑤ 母体 `<core-lib>\Chinese\nlp_data\lexicon_src` → `nlp_data\lexicon_src\`；⑥ `<demos>\NLP_Demo\binary\GBK` → `GBK\`；⑦ `<demos>\NLP_Demo`（89 个演示台的 `.pas`/`.lfm`/`.lpr` 与 `Common\`）→ `demo\`（排除 binary/Temp 与 `.lpi`、`.exe` 等产物，`.lpi` 由 pmmake 生成）；⑧ `<core-lib>\Chinese` 的 8 份母体文档 → `docs\upstream\`；⑨ `<core-lib>\Chinese\nlp_tools\tool_*.pas` 8 个命令行工具 → `tools\` |
| `pascal-unit-rewriter\job.json` | PascalRewriteModelCli 的 `pascal-unit-rewrite/v1` 任务单。**空规则**（units / symbols / custom 均为空）：人类未指定新前缀，按铁律 6 保持 `Z.NLP.*` / `Z.GBK.*` / `Z.*` 原文件名，不自行改名 |
| `pascal-unit-rewriter\Z-NLP.OX2` | 由任务单生成的工作区（五流：Define / Unit / Pattern / Custom / Cfg），可用 PRP 的 GUI 建模器打开。当前为空规则模型 |
| `pascal-unit-rewriter\Z-NLP_Model.OX2` | 由任务单生成的 PRP 执行模型（三流：Unit / Pattern / Custom），供 `PRP.exe -M:<model> -D:<目录>` 使用。当前为空规则模型 |
| `pascal-unit-rewriter\build_report.json` | `PascalRewriteModelCli build` 的报告（`BUILD_OK`，stats 全 0，warnings 空） |
| `verification\summary.md` | 本次发布的构建与实测记录：CodeBuilder 幂等、pmmake 89/89 两次全量通过、PRP 空规则前后哈希比对、9 台演示的 `--selftest` 结果、8 个工具 FPC 试编结果 |
| `verification\selftest\*_selftest.txt` | 9 台演示 `--selftest` 产生的原始文本（从 `demo\Binary\` 原样复制） |

## 原始绝对路径与重跑前提

- `Z-NLP.code_cfg` 的源目录指向母体 `<core-lib>\Chinese`、`<core-lib>`、`<core-lib>\ObjectData` 与演示盘 `<demos>\NLP_Demo`，目标目录 `<repos>\Z-NLP`；`job.json` 的 `source_dir` 为 `<repos>\Z-NLP`，`workspace_output` / `model_output` 为 `<temp>\znlp_scb\prp\`。
- 这些路径是构建机（TestHost-3，Windows Server 2025）的盘符映射：`<core-lib>` 为 Z 系核心库共享盘，`<repos>` 为 Git 仓库共享盘，`<demos>` 为 Lazarus/FPC 演示盘。换机器重跑前请按实际挂载点调整。
- 复现顺序：
  1. 在干净的目标目录用 `codebuilder\Z-NLP.code_cfg` 重新导出（CodeBuilder 会把所有 `{$I}` 改写为相对路径、清洗 `Z.Define.inc`、给无 include 的演示 `.lpr` 补 `{$I ..\..\dep\Z.Define.inc}`；`*.RES` 等二进制不处理）；
  2. `pmmake demo\pmmake.pms` 生成 89 个 `.lpi`，再 `pmmake --build-tree=demo --jobs=8 --mode=Release` 全量编译；
  3. `PascalRewriteModelCli.exe validate/build --spec pascal-unit-rewriter\job.json` 重新生成空规则模型；`PRP.exe -M:<model> -D:<目录>`（PRP 成功也可能返回退出码 1，以日志 `done.` 与产物为准；空规则下只会把 `_504_TriageForm.pas` 规范化为带 UTF-8 BOM）；
  4. 再跑一次 `pmmake demo\pmmake.pms` 与清产物后的 `--build-tree` 编译复验。
- 工具版本：CodeBuilder 为 SourceCodeBuilderTool（headless CLI），PascalRewriteModelCli / PRP 为 2026-12-20 构建版本，pmmake 1.1；源数据文件保持当时的原始字节，未做改写。

## 说明

- `Z-NLP.code_cfg`、`job.json` 中的绝对路径仅用于记录本次构建来源，不代表仓库使用这些路径。
- 本目录的配置文件与模型随仓库按 MIT 分发；其中路径字段是历史记录，不需要也不建议在普通使用者机器上执行。