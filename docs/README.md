# docs —— 母体文档（原样收录）

本目录的 `upstream\` 子目录是从母体 `<core-lib>\Chinese\` 原样复制（未改写字节）的 8 份工程文档：

| 文件 | 内容 |
|---|---|
| `upstream\NLP_README.md` | 母体主手册（126 KB）：各单元设计、数据结构、算法说明、构建与演示记录 |
| `upstream\NLP_HANDOVER.md` | 交接说明（21 KB）：模块职责、数据流、已知边界 |
| `upstream\NLP_AUDIT_REPORT.md` | 代码审计报告 |
| `upstream\NLP_CORPUS_LOADING_REPORT.md` | 语料导入与词表构建报告 |
| `upstream\NLP_XPLAT_MATRIX.md` | 跨平台兼容矩阵 |
| `upstream\NLP_XPLAT_REPORT.md` | 跨平台检查报告 |
| `upstream\Z.NLP.DataPack.md` | `Z.NLP.DataPack` 数据包格式与 API |
| `upstream\Z.NLP.Parse.md` | `Z.NLP.Parse` 分析套件（实体 / 字段 / 表格 / 规则 / 模式归纳） |

## 阅读提示

- 这些文档写于母体开发期，里面提到的 `<core-lib>\Chinese\`、`<demos>\NLP_Demo\` 等绝对路径以及 `nlp_test\`、`nlp_tools\*.lpi` 等开发期文件**在仓库中不存在**，请按本仓库的目录结构（`src\` / `dep\` / `demo\` / `tools\` / `nlp_data\` / `GBK\`）对应阅读。
- 文档中关于 Delphi 演示（`<demos>\NLP_Demo`，89 台 VCL 版）的描述属于母体历史，本仓库只收录并实测了 Lazarus/FPC 的 89 台演示（`demo\`）。
- 母体文档里的实测数字与本次发布在干净仓库内重跑的数字可能不同；本次的构建与自检记录见 `source-data\verification\summary.md`。