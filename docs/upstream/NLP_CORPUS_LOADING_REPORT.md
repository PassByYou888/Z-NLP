# 自然语言知识体系：语料库载入（单文件 / 目录递归 / 内置）与 demo 对齐报告

日期：2026-12-01　库根：`<core-lib>\Chinese`　demo 根：`<demos>\_5NN_NLP_*`　二进制：`<demos>\Binary\_5NN_NLP_*.exe`

## 一、这一轮做了什么

1. **语料库载入成为正式能力**，三条路径在同一层收口，载入后的文档序列、字节内容完全一致：
   - `lkFile` 单文件；
   - `lkDir` 目录（可递归、可掩码、可限深度/文件数）；
   - `lkBuiltIn` 内置数据根（Windows 是 exe 内嵌 RCDATA 解出的目录，unix 是数据根目录或旁挂 pack 包解包缓存）。
2. **`Z.NLP.DataPack.pas` 去掉 FPC 空壳桩**，改为全平台可移植实现：pack 打包、pack 载入、boot 解包在 unix 上真实可用（内嵌 RCDATA 仍只在 Windows）。
3. **88 个 demo 用最终库全量重编**（501–588，589 走它自己的打包脚本），结果 88/88 通过。
4. **501 文本分析台增加“语料来源”三态切换**，把三种载入方式做成可见、可点、自检可验的界面。

## 二、三种载入方式的口径

| 方式 | 入口 | 说明 |
| --- | --- | --- |
| 单文件 | `NLP_Load_Docs_(文件, …)` | 按行切分文档（`File_Per_Doc=False`），或整文件一篇（`True`） |
| 目录 | `NLP_Load_Dir_(目录, …)` | 先收集文件表再**按名字排序**，保证三平台文档顺序一致；支持 `Mask` / `Recursive` / `Max_Files` / `Max_Depth` |
| 内置 | `NLP_Load_From_Root_(相对路径, …)` | 相对数据根解析；文件与目录都支持。数据根来自内嵌包、pack 文件或普通目录 |

三者共用同一个解码器：**只看字节，不看扩展名、不看代码页**。

- UTF-8（带/不带 BOM）→ 正常
- UTF-16 LE / BE（靠 BOM）→ 正常
- GBK → Windows 解码；**unix 明确报“需要 Windows 代码页”，计入 Failed，绝不糊成半截 UTF-8**

`TNLP_Load_Stat` 会给出 `Examined / Loaded / Skipped / Failed / Lines / Bytes / Truncated / Error`，状态栏直接可显示，调用方不必自己数。

## 三、本轮修掉的真实缺陷（都只在 unix 暴露）

1. **`Max_Files` 少算一个文件**：递归分支填满列表后父层循环还会再 Add 一个，Windows 得 3、FreeBSD 得 4。修法是在 `Collect_Files_` 的 Add 之前判上限，并在收集完成后做一次硬截断，同时置 `Truncated`。
2. **路径分隔符硬编码 `\`**：unix 上会生成字面反斜杠文件名，`pack boot rename failed`。改为统一走 `IncludeTrailingPathDelimiter`。
3. **pack 输出父目录缺失直接失败**：`NLP_Pack_Build_` 现在自己 `ForceDirectories`。
4. **掩码语义两处实现**：新增导出 `NLP_Mask_Match_`，打包器与载入器共用一套语义。

## 四、测试矩阵

回归程序 `<core-lib>\Chinese\nlp_tools\load_test.dpr`：全部 fixture 在运行时生成，25 项断言，覆盖编码矩阵、换行、二进制、空文件、注释、256KB 单行、带空格中文路径、目录递归/掩码/上限、内置根、pack→boot→载入。

| 目标 | 编译器 | 结果 |
| --- | --- | --- |
| Windows x64 | FPC 3.2.2 | 25/25 PASS，DIGEST BDF14975 |
| Windows 32 | Delphi 37 dcc32 | 25/25 PASS，DIGEST BDF14975 |
| Windows 64 | Delphi 37 dcc64 | 25/25 PASS，DIGEST BDF14975 |
| FreeBSD 15.1 | FPC 3.2.3 | 25/25 PASS，DIGEST E5892F45 |
| Linux arm64 (Debian) | FPC 3.2.2 | 25/25 PASS，DIGEST E5892F45 |

两档 digest 差异是设计内：Windows 真解 GBK（多一篇文档参与哈希），unix 按契约报“不支持的编码”。

**全库单元编译扫描**（不经过任何 demo，逐个 `Z.NLP*.pas` 单独编译，各自拉起依赖）：

| 目标 | 单元 | 结果 |
| --- | --- | --- |
| Windows x64 FPC | 27 | 27/27 |
| FreeBSD 15.1 FPC | 27 | 26/27（`Z.NLP.Demo` 触发 FPC “Compilation raised exception internally”，见下） |

## 五、demo 侧

**全量重编**：`<temp>\build_all_nlp.ps1`，按项目年代分两组开关（501–582 含 `ReleaseL0` + `ObjectData`，583–588 与它们自己的 `build_NNN.ps1` 一致），589 单独跑 `build_589.ps1`（带打包与资源链接）。

- 88 个 demo：**88 通过**，0 失败。
- 过程中定位到两个构建侧问题，与库无关：
  - 批量脚本里 `-NU$dcu` 被 PowerShell 当字面量传给了 dcc32（`Could not create output file '$dcu\...'`），改为整体加引号。
  - 501 的窗体单元缺 `Z.NLP.Corpus`，`TNLP_Load_Kind` 未声明，补 uses 后通过。

**501 文本分析台的三态界面**：

1. 顶部新增“语料来源（文件 / 目录递归 / 内置数据根）”下拉框，默认 `2 内置数据根 corpus`；
2. “载入语料”按钮按当前模式分别走 `TOpenDialog`（选文件）、`TFileOpenDialog`（选目录，`fdoPickFolders`）、内置根相对路径；
3. 状态栏显示 `NLP_Load_Stat_Text_` + 实际源路径 + 数据根；
4. 自检扩展到 17 项，三种来源各断言一次：`source_dir_recursive docs=400`、`source_single_file docs=3`、`source_built_in docs=3`，末了回落到默认内置语料。

501 自检结果：**CHECKS=17 PASS=17 FAIL=0**（`<demos>\Binary\nlp_data\output\501\selftest.txt`）。

顺带验证的重型 demo：**583 解析知识台 48/48 PASS**。

踩坑记录（值得留在库里）：编辑 `.pas` 时若丢掉 UTF-8 BOM，Delphi 37 会按 ANSI 解释中文常量，界面筛选与内置路径立刻“看起来都坏了”——本轮 filter 断言失败就是这个原因，补回 BOM 后一次通过。

## 六、待补与口径声明

1. **unix 的“内置”**等价于“数据根目录或旁挂 pack 文件解包缓存”，**不是** exe 内嵌 RCDATA。Windows 才是真·内嵌。需要的话在打包工具里生成 `.zdb` 随包分发即可，调用同一句 `NLP_Load_From_Root_`。
2. **GBK 语料在 unix 上不支持**，会明确失败而非静默降级。要么转成 UTF-8 入库，要么在 Windows 侧预处理。
3. FreeBSD 扫描 26/27：`Z.NLP.Demo`（端到端演示壳，走 `Z.FastGBK` 一系）在 FreeBSD 上触发 FPC 的 `Z.Core.BigList.inc(144,61) Compilation raised exception internally`，属编译器内部错误而非代码错误——同一单元在 Windows FPC 下正常，`load_test` 在 FreeBSD 上也正常编译同一批依赖。Linux arm64 只跑了 load_test 全链路（编译约 322 秒），未做 27 单元扫描。
4. Delphi 侧本轮只覆盖 win32 / win64；Android / iOS / macOS 的 Delphi 目标与全库 FPC sweep 未纳入本轮。

## 七、复跑命令

```powershell
# 五个目标的语料载入回归（Windows FPC）
cd <core-lib>
ppcx64 -Mdelphi -O- -B -FE <temp>\loadtest\win -FU <temp>\loadtest\win\pu `
  -FuX:\Chinese -FuX:\ -FuX:\ObjectData -FiX:\ -FiX:\Chinese `
  <core-lib>\Chinese\nlp_tools\load_test.dpr
<temp>\loadtest\win\load_test.exe

# demo 全量重编
pwsh -File <temp>\build_all_nlp.ps1
pwsh -File <temp>\build_all_nlp.ps1 -Only '_501_NLP_TextLab'

# 501 自检
<demos>\Binary\_501_NLP_TextLab.exe --selftest
# 结果：<demos>\Binary\nlp_data\output\501\selftest.txt
```
