# Z.NLP 代码审计与交付报告（第三轮）

本轮按你收窄后的口径执行：测试只保 **Windows / Linux / FreeBSD / 安卓 64 位** 四格，
其余平台不再重跑；主体工作从「能不能编、能不能跑」转到「代码本身对不对、安不安全、
崩不崩、漏不漏」。审计范围是 `<core-lib>\Chinese\Z.NLP*.pas` 全量 27 个单元，重点读的是**会把
外部数据变成路径、指针、循环**的那些地方。

## 一、结论速览

| 维度 | 结论 | 证据 |
|---|---|---|
| 正确性 | 无语义回归 | 三平台 `DIGEST A8D28A64` 与改动前逐字节一致；分词/主题/情感/评估各指标全同 |
| 安全性 | 修掉 1 个任意文件写 | 解包条目名未净化就拼路径（`Z.NLP.DataPack.pas`），已加净化函数 + 深度上限 |
| 稳定性 | 修掉 1 个必崩点 | 无 GBK 字典时 `bigWordDict` / `GBKCache` nil 解引用，Windows 上是 `EAccessViolation`，unix 上是 SIGSEGV |
| 内存 | 零泄漏 | FPC `-gh`：23032106 块分配 / 23032106 块释放 / **0 unfreed**；Delphi `ReportMemoryLeaksOnShutdown` 无输出 |
| 性能 | 19 秒内跑完整套探针 | 20 次连跑 avg 17.6 s、max 18.5 s，digest 20/20 一致 |
| Demo | 89 个全部能起、抽样界面正常 | 88 个 `window-up` + 1 个正则误判（实为正常出窗）；4 个抽样截图逐张看过 |

## 二、修掉的两个缺陷

### 1. 解包路径穿越（安全，`Z.NLP.DataPack.pas`）

原来的 `Extract_Field_` 直接把容器里的条目名拼成目标路径：

```pascal
fn := umlCombineFileName(ToDir_, itmSrHnd.Name).Text;
fs := TCore_FileStream.Create(fn, fmCreate);   // 无条件写
```

`umlCombineFileName`（`Z.UnicodeMixedLib.pas:2118`）只是字符串拼接，**不做任何合法化**。
包一旦来自第三方、条目名写成 `..\..\Startup\x.bat` 或 `<workspace>`，就是一次任意文件写；
条目/子字段无限嵌套还能把栈打穿。

修复（`NLP_Pack_Safe_Name_`，声明 207 行、实现在 687 行）：

- 折叠 `\` → `/`，先剥掉 `<core-lib>` 盘符前缀、再删掉其余 `:`（Windows 文件名不合法）；
- 按 `/` 严格切段（`StrictDelimiter`），丢掉空段、`.`、`..`；
- 剔除 TAB / CR / LF，逐段 Trim；
- 空名直接跳过（760 / 788 行），不落到 `fmCreate`；
- `Extract_Field_` 与 `Count_Items_` 增加 `Depth_` 参数，`> 12` 报 `field nesting deeper than 12, skipped`
  并放弃该子树（733 / 745 / 802 行）。真实包三层深，12 已经远超格式本身。

净化函数同时公开（`interface` 207 行），打包工具可以在写入前先校验，不必等解包时才发现。

回归用例 22 条（`<core-lib>\Chinese\nlp_tools\packsafe_test.dpr`，`RESULT PASS`），其中：

| 输入条目名 | 落盘路径 |
|---|---|
| `../../evil.txt` | `evil.txt` |
| `/etc/passwd` | `etc\passwd` |
| `<Windows>\x.txt` | `Windows\x.txt` |
| `\\server\share\x.txt` | `server\share\x.txt` |
| `a/../../../../etc/passwd` | `a\etc\passwd` |

### 2. 无字典时 nil 解引用崩溃（稳定性，`Z.NLP.Tokenizer.pas`）

`bigWordDict`（`Z.GBKMediaCenter.pas:104`）只在字典加载成功时才创建（`:700` / `:765`），
加载失败就一直是 nil；Tokenizer 里 5 处裸调 `bigWordDict.Exists`、`MaxMatchChar_` 裸读
`bigWordDict.MaxKeySize`。没有 GBK 字典的机器上必崩——Windows 实测
`EAccessViolation`（`-gl` + 符号化定位在 Tokenizer 第 508 行那一版），FreeBSD / Linux arm64
是 `rc=139`。

修复分两层，第二层才是关键：

- **第一层（守卫）**：5 处查找改 `((bigWordDict <> nil) and bigWordDict.Exists(x))`
  （335 / 347 / 440 / 461 / 512 行）；`MaxMatchChar_` 在 nil 时回落到常量
  `NLP_HardMaxMatchChars = 48`（121 / 531–537 行）；`CharDict = nil` 时 `GBKString` 改走
  `NormalizeChars_`（647–649 行），避免文本被折成空串。
- **第二层（真凶）**：`IsChinese_` 原先第一步就调 `IfChineseChar`，它绕到 `Z.FastGBK`
  的 `GBKCache`（`Z.FastGBK.pas:46`）——那张表在字典没加载时是**未初始化内存**，读它就是
  SIGSEGV，守卫再多也没用。现已改成纯 Unicode 区间判定
  （`$3400–$4DBF` / `$4E00–$9FFF` / `$F900–$FAFF`，169 行起），不再触碰词典缓存。
  代价写在注释里：GBK 表里极少数区间外字符会被当成非中文，只损失一个分词边界。

附带小修：词频表加载的 `val := val*10 + digit` 对超长数字串会整形溢出（`-Co` 下抛
`EIntOverflow`），超过 10000000 直接钳制（258–259 行）。

## 三、验证数据（全部实测，不是推演）

### 正常模式：三平台同一份基线

| 指标 | Windows x64（FPC） | FreeBSD 15.1 | Linux arm64 |
|---|---|---|---|
| 五张基表 | `tables=5 stop=2143 freq=840764 domain=332336 idf=170308 sent=2656` | 同 | 同 |
| 扩展表 | `ext.freq=810 ext.domain=344 ext.sent=1122 ext.mod=79` | 同 | 同 |
| SEG1 | 这家+餐厅+菜品+新鲜+服务态度+特别+价格+公道+下次+还会+再来 | 同 | 同 |
| EVAL | dev 112/115 (97.4%)，holdout 27/44 (61.4%) | 同 | 同 |
| TOPIC | `tokens=634 tagged=270` | 同 | 同 |
| DIGEST / 结果 | `A8D28A64` / `RESULT PASS` | `A8D28A64` / `PASS` | `A8D28A64` / `PASS` |

### 降级模式（把字典目录整个隐藏）

| 平台 | 结果 | 说明 |
|---|---|---|
| Windows x64 | `PASS`，`A8D28A64` | 内嵌资源还在，等价正常模式 |
| FreeBSD 15.1 | `FAIL 2`，`CC8C4C80` | 不再崩；仅两条情感极性判定失败（全 neutral） |
| Linux arm64 | `FAIL 2`，`CC8C4C80` | 同上；分词 token 数 632 vs 基线 634，主题仍一致 |

降级不是支持配置：情感词表要靠 `CharDict` 把中文折成查找键，没有字典就只能给 neutral。
但**从「进程直接死」变成「结果退化」**，这一格的差别就是本轮最主要的稳定性收益。

### 泄漏与稳定性

```
# FPC -gh（最终构建，含本轮全部改动）
23032106 memory blocks allocated : 1050095325/1105246344
23032106 memory blocks freed     : 1050095325/1105246344
0 unfreed memory blocks : 0
```

Delphi 侧 `<demos>\_589_NLP_PackDesk\leakcheck.dpr`（`ReportMemoryLeaksOnShutdown := True`）
退出时没有任何 leak 报告行。稳定性：Windows 20 次连跑，digest 20/20 = `A8D28A64`，
avg 17.6 s、max 18.5 s。

## 四、改动单元的编译复验

只重编受影响的单元，目标覆盖桌面 + 交叉全套：

| 单元 | win32 | win64 | android32 | android64 | ios64 | linux64 | osx64 | osxarm64 |
|---|---|---|---|---|---|---|---|---|
| `Z.NLP.Tokenizer.pas` | ok | ok | ok | ok | ok | ok | ok | ok |
| `Z.NLP.DataPack.pas` | ok | ok | ok | ok | ok | ok | ok | ok |

FPC 侧 Windows x64 / FreeBSD 15.1 / Linux arm64 的探针整包重编通过（`-Cr -Co -Ct`）。

## 五、四平台状态（按你收窄后的口径）

| 目标 | 状态 | 证据 |
|---|---|---|
| Windows x64 | ✅ 跑通 | 27/27 逐单元编译 + 运行时 `RESULT PASS` |
| Linux（arm64 真机，Debian 13.6） | ✅ 跑通 | 27/27 编译 + `PASS A8D28A64`；x64 侧有 `dcclinux64` 编译级证据 |
| FreeBSD 15.1 | ✅ 跑通 | 27/27 编译 + `PASS A8D28A64` |
| 安卓 64 位手机模拟器 | ⚠️ 本机不可行 | 见下 |

安卓模拟器这条路在本机是硬件级不可行，不是没试：

- 当前环境未启用硬件加速，WHPX 用不上；SDK 里只有 `<Android>\emu29tmp\emulator`（26.1.4），没有
  `system-images` / `adb` / `platforms` / `build-tools`。
- AVD `mqtt34`（x86_64/android-34）报
  `x86_64 emulation currently requires hardware acceleration`；
  旧 AVD `arm24`（armeabi-v7a）报 `CPU Architecture 'arm' is not supported by the QEMU2 emulator`。
- 换成 37.3.10 的 emulator 同样卡在加速与架构两条上。

替代证据（能拿到的最强一组）：**Android arm64 交叉编译 27/27 全过**，且**同一套 arm64
机器码在 Linux arm64 真机上 `RESULT PASS`**。要真开模拟器，需要启用系统硬件加速
并重启测试机——这是系统级动作，本次未改动。

## 六、Demo 检查

89 个 demo（501–589，`<demos>\Binary\_5NN_*.exe`；`pack_nlp_data.exe` 是打包工具不计入）
逐个启动 3–5 秒、记录窗口标题与退出码：

- **88 个 `window-up`**，1 个被判 `dialog`——`_551_NLP_LogisticsException.exe`，
  原因是它的窗口标题里带 “Exception” 字样被正则误伤，实际就是正常出窗，累计 **89/89 全部起得来**。
- 抽样 4 个截图核验界面（`<demos>\Binary\shots\screen_*.png`）：
  - **501 文本分析台**：400 行语料分析完成，字数/词数/关键词/情感/强度/原文齐全，右侧详情面板给出 tokens / chars / 关键词权重；
  - **551 物流异常台**：业务输入 → 自动分拨 → 标注数据 → 训练评估三栏同屏，72 条样本、三栏准确率、错样复判表全部有数；
  - **583 解析知识台**：粘贴的工单被解析成 19 个实体、6 个关键字段、7×2 张表，运行日志逐条给出耗时；
  - **589 数据打包台**：内嵌包 11.3 MB → 32 文件 / 33.3 MB，热缓存 `0 毫秒`，状态栏「数据已解包，可以跑 NLP 了」。
- 589 另外做了全链路复核：今天用新源码整套重编后，冷缓存 `unpacked 32 files / 33.3 MB in 672 ms`、
  热缓存 `0 ms`、`pipeline init: 5 resources ready=TRUE`、`tokens: 9`、`keywords 5`、`polarity positive`。
- 说明一句：除 589 外，其余 demo 的 exe 还是 11-29 / 11-30 的构建产物。本轮两处改动是
  nil 守卫与路径净化，在「自带 GBK 资源 + 自带 nlp_data」这个 demo 的标准配置下不改变行为
  （89 个烟测就是拿旧 exe 跑的，全部正常）。要我把 501–588 也全部重编一遍，说一声就行。

## 七、已知限制（如实写在这里，不藏）

1. **Delphi 侧无字典时的降级更弱**：`leakcheck.exe`（没编 GBK 资源）跑同一句话得到
   `tokens: 33`、`keywords 0`、`polarity neutral`——逐字切分。FPC 在同样条件下还能给出
   正确的 11 词。不崩、不漏，但降级质量不如 FPC。要拉平得再改 Delphi 侧的编码路径，本轮没动。
2. **安卓只有编译级 + 同架构运行时证据**，没有真正的模拟器/真机跑。
3. **FPC 3.2.2/3.2.3 偶发 `TBigList<T_>` 内部错误**：矩阵脚本命中即清缓存重编一次，属编译器脾气，不是代码问题。
4. 解码细节：`Embedded_` 的包仍只支持 zlib 系 codec，这是既定设计，未改。

## 八、复跑命令

```powershell
# Windows 探针（正常模式）
<temp>\audit_win\nlp_xplat.exe <core-lib>\Chinese\nlp_data        # 期望 DIGEST A8D28A64 / RESULT PASS

# Windows 探针（泄漏模式）
<temp>\audit_heap\nlp_xplat.exe <core-lib>\Chinese\nlp_data       # 末尾 0 unfreed memory blocks

# 净化函数回归
<temp>\packsafe\packsafe_test.exe                          # 期望 RESULT PASS（22 条）

# FreeBSD（同网段）
python <core-lib>\server\CrossSocket_FPC\ai_test\tools\rssh_port.py 192.0.2.105 22 root <password> exec 'cd /tmp/nlpx && ./arm_run.sh'

# Linux arm64（先切到 Win11-TestHost 环境，VM 未起则先跑 <temp>\temp4\aarch64\start_debian_headless.ps1）
python <core-lib>\server\CrossSocket_FPC\ai_test\tools\rssh_port.py 127.0.0.1 2226 root <password> exec 'cd /tmp/nlpx && ./arm_run.sh'

# Delphi 泄漏
& '<demos>\_589_NLP_PackDesk\leakcheck.exe'                      # 退出无 leak 行即零泄漏

# 589 全链路
& '<demos>\_589_NLP_PackDesk\build_589.ps1'; & '<demos>\_589_NLP_PackDesk\bootcheck.exe'

# demo 烟测 / 抽样截图
pwsh -File <temp>\demo_smoke.ps1
pwsh -File <temp>\shot_screen.ps1 -Exe '<demos>\Binary\_501_NLP_TextLab.exe' -OutDir <demos>\Binary\shots
```

## 九、交付物

| 文件 | 说明 |
|---|---|
| `<core-lib>\Chinese\Z.NLP.DataPack.pas` | 新增 `NLP_Pack_Safe_Name_`，解包路径净化 + 深度上限 12 |
| `<core-lib>\Chinese\Z.NLP.Tokenizer.pas` | 5 处 nil 守卫、`IsChinese_` 改纯 Unicode 区间、词频计数钳制 |
| `<core-lib>\Chinese\nlp_tools\packsafe_test.dpr` | 22 条净化用例（`RESULT PASS`） |
| `<core-lib>\Chinese\NLP_XPLAT_REPORT.md` | 上一轮跨平台编译 + 运行时报告 |
| `<core-lib>\Chinese\NLP_XPLAT_MATRIX.md` | 27 × 11 逐单元矩阵明细 |
| `<core-lib>\Chinese\NLP_HANDOVER.md` | 交接说明 |
| `<demos>\_589_NLP_PackDesk\leakcheck.dpr` | Delphi 泄漏检查程序 |
| `<demos>\demo_smoke.csv` | 89 个 demo 启动烟测明细 |
| `<demos>\Binary\shots\screen_*.png` | 4 张抽样界面截图 |
