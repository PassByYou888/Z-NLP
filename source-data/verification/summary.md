# Z-NLP 发布构建与实测记录（2026-12-20，TestHost-3 / Windows Server 2025 x64）

本目录保存本次发布时在构建机上的原始输出摘要与 9 台演示的自检文本。所有命令均为实际执行，未做手工改写（自检文本原样复制自 `demo\Binary\*_selftest.txt`）。

## 1. CodeBuilder（SourceCodeBuilderTool，headless CLI）

配置：`source-data\codebuilder\Z-NLP.code_cfg`（9 条规则）。`--check-config` 退出码 0；`--dry-run` 计划 616 个文件、0 警告。

正式导出摘要：

```text
rules used     : 9
files selected : 616
files copied   : 558
files excluded : 0
files patched  : 57
files unchanged: 0
files verified : 94
directives ok  : 57
directives bad : 0
errors         : 0
RESULT: SUCCESS
```

再次执行（幂等性验证）：`files copied 0 / patched 0 / unchanged 616 / directives bad 0 / RESULT: SUCCESS`。

## 2. PascalMake（pmmake 1.1）基线编译

```text
pmmake demo\pmmake.pms            -> projects=89 dproj=0 lpi=89 failed=0 warnings=0
pmmake --build-tree=demo --jobs=8 --mode=Release
                                   -> tree=89 ok=89 failed=0 skipped=0 elapsed=164.3s
```

FPC 3.2.2 / Lazarus 4.8（lazbuild 4.8），目标 x86_64-win64；89 个 exe 约 295 MB，全部位于被 `.gitignore` 忽略的 `demo\Binary\`。

## 3. PascalUnitRewriteTool（PRP）空规则模型

人类未指定新的命名空间前缀，按知识库铁律 6 保持母体 `Z.NLP.*` / `Z.GBK.*` / `Z.*` 原名，不自作主张起名。任务单 `source-data\pascal-unit-rewriter\job.json` 的 `units` / `symbols` / `custom` 均为空。

- `PascalRewriteModelCli.exe validate` → `VALIDATION_OK`（stats: define=0 unit=0 pattern=0 custom=0）。
- `PascalRewriteModelCli.exe build` → `BUILD_OK`，生成 `Z-NLP.OX2`（783 B）与 `Z-NLP_Model.OX2`（578 B）。
- 在发布树副本（581 个文件）上执行 `PRP.exe -M:Z-NLP_Model.OX2 -D:<副本>`：日志以 `done.` 结束（PRP 退出码为 1，与 Z-H265 轮记录一致）。

逐文件 SHA-256 前后比对：**580 个文件字节一致；1 个文件变化**：

| 文件 | 变化 | 说明 |
|---|---|---|
| `demo\_504_NLP_TriageDesk\_504_TriageForm.pas` | 22,559 → 22,562 字节，文件头增加 UTF-8 BOM（`EF BB BF`） | PRP 重写该窗体单元时的编码规范化；其余字节逐一相同。已把该 BOM 状态落回发布树。 |

## 4. PRP 之后的二次生成与清产物全量重建

```text
pmmake demo\pmmake.pms            -> projects=89 dproj=0 lpi=0 failed=0 warnings=0  corrected=0 kept=89
清除 demo\Temp 与 demo\Binary 后：
pmmake --build-tree=demo --jobs=8 --mode=Release
                                   -> tree=89 ok=89 failed=0 skipped=0 elapsed=137.6s
```

## 5. 本仓库 exe 的运行自检（`--selftest`，数据根由 `Z.NLP.Env` 自动搜索到 `<repos>\Z-NLP\nlp_data`）

| Demo | 自检结果 | 备注 |
|---|---|---|
| `_501_NLP_TextLab` | 17/17 PASS | 加载 400 篇语料，17 项全过；截图 `demo\screenshots\_501_NLP_TextLab_screen.jpg` |
| `_502_NLP_ClassifyDesk` | 11/11 PASS | |
| `_516_NLP_SentimentDesk` | 16/16 PASS | 首次运行因 exe 旁无 `GBK\CharDict.BuildIn` 为 15/16；把仓库根 `GBK\` 复制到 `demo\Binary\GBK\` 后重跑 16/16 |
| `_530_NLP_ResumeDesk` | 56/57，1 项 FAIL | 唯一失败项 `source.file`：演示自检硬编码断言默认语料文件名等于 exe 旁的 `_530_NLP_ResumeDesk_resumes.txt`；干净仓库里演示按设计回退到 `nlp_data\corpus\resume_demo\resumes.txt`，候选 12 条、8 列、排序等 56 项均通过（演示自身断言未适配仓库回退路径） |
| `_531_NLP_ContractDesk` | 63/63 PASS | |
| `_540_NLP_HazardDesk` | 89/89 PASS | |
| `_583_NLP_ParseLab` | 92/92 PASS | |
| `_586_NLP_InduceDesk` | 100/100 PASS | |
| `_589_NLP_PackDesk` | 72/72 PASS | |

合计 517 项检查，516 项通过，1 项为上述演示断言问题。

## 6. 命令行工具（`tools\`）

8 个 `tool_*.pas` 在临时目录用 FPC 3.2.2 逐一直接编译（`fpc -Fu<仓库>\src;<仓库>\dep -Fi<仓库>\src;<仓库>\dep tool_xxx.pas`）：**8/8 编译通过**（未纳入 pmmake 门禁，仓库中只保存源码，未提交 exe）。

## 7. README 最小示例

`README.md` / `README_en.md` 中的 `znlp_hello` 示例在仓库根目录上下文用 FPC 3.2.2 编译并运行，实测输出：

```text
ready=TRUE
tokens=自然语言处理 中文 文本 结构化 数据
polarity=positive
score= 1.4213860000000000E+000
```