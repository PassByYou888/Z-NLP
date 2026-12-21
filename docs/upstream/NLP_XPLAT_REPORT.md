# Z.NLP 逐文件跨平台编译 + 运行时验证报告（第二轮）

口径没变：单元清单取自 `<core-lib>\Chinese\Z.NLP*.pas`，共 **27 个**，每个单元在目标平台上单独
产出自己的 `.ppu` / `.dcu`，缺一个都不算通过。本轮把上一轮那份矩阵**整轮重跑**了一遍，
并在此基础上把 FreeBSD / Linux-ARM64 的中文分词运行时也跑通了。

## 一、编译矩阵：11 个目标 × 27 单元 = 297 次逐文件编译，全部通过

| 目标 | 编译器 | 单元 | 结果 | 缓存方式 |
|---|---|---|---|---|
| Windows x64 | FPC 3.2.2 `ppcx64` | 27 | 27/27 | 每单元独立 `-FU`（`-O-`） |
| Windows Win32 | Delphi 37 `dcc32` | 27 | 27/27 | 共享 `-N0` |
| Windows Win64 | Delphi 37 `dcc64` | 27 | 27/27 | 共享 `-N0` |
| Android arm64（手机） | Delphi 37 `dccaarm64` | 27 | 27/27 | 共享 `-N0` |
| Android arm（手机） | Delphi 37 `dccaarm` | 27 | 27/27 | 共享 `-N0` |
| iOS arm64（手机） | Delphi 37 `dcciosarm64` | 27 | 27/27 | 共享 `-N0` |
| Linux x64 | Delphi 37 `dcclinux64` | 27 | 27/27 | 共享 `-N0` |
| Linux arm64 | FPC 3.2.2 `ppca64` | 27 | 27/27 | 共享 `-FU` + 清缓存重试（9 次触发） |
| FreeBSD 15.1 | FPC 3.2.3 `fpc` | 27 | 27/27 | 共享 `-FU` + 清缓存重试（9 次触发） |
| macOS arm64 | Delphi 37 `dccosxarm64` | 27 | 27/27 | 共享 `-N0` |
| macOS x64 | Delphi 37 `dccosx64` | 27 | 27/27 | 共享 `-N0` |

逐单元明细见 `NLP_XPLAT_MATRIX.md`（`nlp_tools\xplat_report.ps1` 从各平台 CSV 汇总生成，
本轮修掉了它把单元格写成空白的索引 bug）。

`retried=9` 不是代码问题：FPC 3.2.2/3.2.3 在实例化 `TBigList<T_>` 时偶发
`Compilation raised exception internally`，中断会留下半写的 `.ppu`；脚本命中即清缓存重编一次，
这 9 个单元重编后全部 `rc=0` 并产出 `.ppu`。

## 二、运行时：Windows / FreeBSD / ARM64 三台机器逐行一致

同一个探针、同一份 `nlp_data`，三台机器输出 16 行里 15 行逐字节相同（只有 `PLATFORM` 行按平台命名）：

| 指标 | Windows x64 | FreeBSD 15.1 | Linux arm64 |
|---|---|---|---|
| LOAD（五张基表） | `tables=5 stop=2143 freq=840764 domain=332336 idf=170308 sent=2656` | 同 | 同 |
| 扩展表 | `ext.freq=810 ext.domain=344 ext.sent=1122 ext.mod=79` | 同 | 同 |
| SEG1 | 11 词：这家+餐厅+菜品+新鲜+服务态度+特别+价格+公道+下次+还会+再来 | 同 | 同 |
| SEG2 / SEG3 / SEG4 | 10 / 8 / 7 词 | 同 | 同 |
| SENT1..4 | `5.592549 / -5.244522 / -6.000000 / 3.442384` | 同 | 同 |
| EVAL dev | 112/115，blind=0，97.4% | 同 | 同 |
| EVAL holdout | 27/44，blind=4，61.4% | 同 | 同 |
| TOPIC | 83/88，`tokens=634 tagged=270` | 同 | 同 |
| DIGEST | `A8D28A64` | `A8D28A64` | `A8D28A64` |

`RESULT PASS`，退出码 0。DIGEST 现在是可以跨机对比的不变量——上一轮它不是，原因见下节第 4 条。

## 三、这轮挖出来的五个问题（全部已修，都不是「库编不过」）

1. **stage 把两棵源码树的 include 混在了一起**。`<core-lib>` 根目录的 `Z.Core.Hash_Tool.inc` 是
   新版（48230 字节，含 `FTrack_Queue`），`<core-lib>\Chinese\nlp_test\zsrc` 镜像自带的是旧版
   （47926），而镜像的 `Z.Core.pas` 也是旧版。`xplat_stage.ps1` 原来无条件用根目录的 include
   覆盖镜像版，结果「旧 `Z.Core.pas` + 新 include」在 ARM64 上炸出 9 处
   `Identifier not found "FTrack_Queue"`。已改为**先取镜像自带、只补缺失、绝不覆盖**。
2. **镜像目录里残留旧 `.ppu` / `.o`**。Windows 侧 6 个单元（Corpus / Demo / Pipeline /
   Sentiment / Tokenizer / Vector）报 `Z.Core.BigList.inc(144,61) Fatal: Internal error 200510011`，
   而 `Z.Core` 单独编译、探针整包 `-B` 编译都正常——因为矩阵加载了镜像里那份来路不明的
   `Z.Core.ppu`。清掉 74 个二进制产物后，同一脚本立刻 27/27。
3. **`Z.FastGBK` 不认 `gbk` 子目录（库级缺口，已改库）**。它只在 `$Z_GBK_DIR`、exe 同级、cwd
   三处找 `FastGBK.BuildIn`，而 `Z.GBKMediaCenter` 早就支持 `GBK` / `gbk` 子目录。unix 上没设
   环境变量时字典加载不到，`IfChineseChar` 全 FALSE，分词静默变成 0 词。已把候选顺序补齐为
   `$Z_GBK_DIR → exe → exe\GBK → exe\gbk → cwd → cwd\GBK → cwd\gbk`。改完 FreeBSD 在**不设
   `Z_GBK_DIR`** 时直接 PASS，这不再是部署侧的权宜之计。
4. **探针的 DIGEST 按原始字节算，跨平台必然不同**。FPC 下 `SystemString = AnsiString`，字节
   跟着宿主代码页走：Windows 存的是 CP936，unix（带 `cwstring`）存的是 UTF-8。同一串文本
   两边哈希出 `53F94BAD`（GBK 字节）与 `A8D28A64`（UTF-8 字节），看上去像分词结果不一致。
   已改成先经 `UnicodeString` 再取 UTF-8 做 FNV，两台机器回到同一个 `A8D28A64`。
5. **`-FE` / `-FU` 传参方式错误导致 Windows 探针根本没更新**。把目录作为独立参数传给 fpc 会
   被当成源文件名（`Only one source file supported`），新 exe 落到当前目录，原来那个还是旧
   二进制——两次「补丁没生效」的假结论都是这么来的。现在统一用 `-FE<dir>` / `-FU<dir>` 连写。

## 四、源码改动清单（本轮）

| 文件 | 改动 |
|---|---|
| `<core-lib>\Chinese\Z.FastGBK.pas` | 字典搜索加 `GBK` / `gbk` 子目录（exe 与 cwd 各一遍），与 `Z.GBKMediaCenter` 对齐；已同步 `zsrc` 镜像与三台机器 |
| `<core-lib>\Chinese\nlp_tools\xplat_stage.ps1` | include 改为按树隔离、只补缺失；保留 `lexicon/corpus` 计数校验 |
| `<core-lib>\Chinese\nlp_tools\xplat_matrix_win.ps1` | 加 `-O-`（默认 -O2 会在同一行炸出内部错误）、命中内部错误清缓存重编一次并标注 |
| `<core-lib>\Chinese\nlp_tools\xplat_report.ps1` | 修 per-unit 单元格空白（`PSCustomObject` 不支持字符串索引） |
| `<core-lib>\Chinese\nlp_test\xplat\nlp_xplat.pas` | `Add_` 改走 `UnicodeString → UTF-8`；DIGEST 成为跨平台不变量 |

`Z.NLP.DataPack.pas` 与 `Z.NLP.DemoUI.pas` 的平台处理沿用上一轮（真移植 / 守卫
`{$IF DEFINED(FPC) OR NOT DEFINED(MSWINDOWS)}`），本轮重跑全部通过，无回退。

## 五、给使用者的三条硬约定（写进代码注释，也在这里写一遍）

- **unix 上 FPC 必须链接 `cwstring`**。否则 `DefaultSystemCodePage = 646`，
  `TEncoding.Default` 把 UTF-8 语料按 Latin-1 解，中文全变乱码、分词 0 词；把 `cwstring`
  加进 `uses` 即可，无需改库。
- **字典位置**：`$Z_GBK_DIR` 优先，其次 exe 同级的 `GBK` / `gbk` 子目录，再其次当前目录下的
  `GBK` / `gbk`。三者都没有就只剩内嵌 PE 资源（仅 Windows）。
- **源码树里不要留 `.ppu` / `.o`**。它们会让「同一份源码在不同目录编出不同结果」，
  上面第三节第 2 条就是这么来的。

## 六、行为回归（589 打包演示）

用本轮源码重编 `_589_NLP_PackDesk.exe`（18.30 MB）后跑 `bootcheck.exe`，全部与基线一致：

```
pack in exe  : TRUE key=11822168-48C228D1
boot ok      : TRUE in 0 ms
banner       : data: embedded pack 11.3 MB (zlib, 2.95x) -> 32 files / 33.3 MB
pipeline init: 5 resources, ready=TRUE
               stop=2143 freq=840764 domain=332336 idf=170308 sentiment=2656
tokens       : 9   这家 餐厅 菜品 新鲜 服务态度 特别 下次 还会 再来
keywords     : 5
polarity     : positive
```

（控制台里若看到 `���` 那是 cmd 代码页解码问题，用 CP936 读同一份输出即正常，见上面 tokens 行。）

## 七、仍然缺的一格（如实说明）

- 「手机」是**编译级覆盖**：Delphi 的 Android arm / arm64 / iOS arm64 三个交叉编译器全过，
  但没有真机或模拟器跑运行时；FPC 侧无 `ppcross*`，FPC-Android 不可测。
- Linux x64 只有 Delphi 编译级证据（`dcclinux64`）；运行时证据来自 Linux arm64（FPC `ppca64`）。

## 八、怎么复跑

```powershell
# stage（先跑这个，两台 unix 机器用的是同一份）
pwsh -File <core-lib>\Chinese\nlp_tools\xplat_stage.ps1            # 输出 data staged: lexicon=17 corpus=15
tar -czf <temp>\nlpx.tgz -C <temp> nlpx

# Windows / FPC 逐文件
pwsh -File <core-lib>\Chinese\nlp_tools\xplat_matrix_win.ps1 -Out <temp>\nlp_matrix_win.csv

# Delphi 桌面 + 交叉（每个目标一条）
pwsh -File <core-lib>\Chinese\nlp_tools\xplat_matrix_delphi_x.ps1 -Compiler "...\bin\dcc32.exe"       -Lib "...\lib\win32\release"       -Out <temp>\nlp_matrix_delphi32.csv   -Work <temp>\dx\win32
pwsh -File <core-lib>\Chinese\nlp_tools\xplat_matrix_delphi_x.ps1 -Compiler "...\bin\dccaarm64.exe"   -Lib "...\lib\android64\release"   -Out <temp>\nlp_matrix_android64.csv -Work <temp>\dx\android64

# FreeBSD / Linux-ARM64（FPC）
sh ./xplat_matrix_posix.sh /tmp/nlpx /tmp/nlp_matrix.csv shared

# 汇总
pwsh -File <core-lib>\Chinese\nlp_tools\xplat_report.ps1 -Out <core-lib>\Chinese\NLP_XPLAT_MATRIX.md
```

探针（运行时）：

```
fpc -B -O- -Mdelphi -Fusrc/zsrc -Fusrc/chinese -Fusrc/objectdata \
    -Fisrc -Fisrc/zsrc -FU/tmp/nlpx/pu -FE/tmp/nlpx nlp_xplat.pas
./nlp_xplat /tmp/nlpx/nlp_data        # 期望 DIGEST A8D28A64 / RESULT PASS
```
