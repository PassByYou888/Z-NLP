# dep —— 依赖目录说明

本目录不是可选的“示例依赖”，而是 `src\` 里的 30 个中文 NLP / GBK 单元与 `tools\` 的 8 个命令行工具能够编译、`demo\` 的 89 个演示台能够运行所需的**最小传递闭包**，共 **90 个文件**（40 个 `.pas`、48 个 `.inc`、2 个 `.obj`）。

它由 `src\` 与 `tools\` 的源码按编译期真实引用关系（`uses` + `{$I}` + `{$L}` + `{$RESOURCE}`，并递归扫描 `.inc` 中的 include）计算得出；文件来自 Z 系母体根目录 `<core-lib>`（39 个单元）与 `<core-lib>\ObjectData\`（`Z.ZDB.FilePackage_LIB.pas`），保留 `Z.*` 原文件名，没有改名。

## 为什么中文 NLP 本体需要这个目录

- `src\Z.NLP.Corpus.pas` / `src\Z.NLP.DataPack.pas` 的词表、语料包读写依赖 ZDB 家族：`Z.ZDB.pas`、`Z.ZDB2.pas`、`Z.ZDB.ItemStream_LIB.pas`、`Z.ZDB.ObjectData_LIB.pas`、`Z.ZDB.FilePackage_LIB.pas`、`Z.ZDB2.FileEncoder.pas`。
- `src\Z.NLP.Env.pas` 的数据根解析、`src\Z.NLP.Pipeline.pas` 的管道门面、各 `Z.NLP.*` 单元都直接或间接依赖 Z 系基础库：核心运行时、字符串、内存流、哈希列表、解析器、状态输出、JSON、压缩/加密、MD5 等。
- `Z.Define.inc` 是所有 Z 系单元的总开关与公共定义文件，放在 `dep\` 根；`src\` 的各单元通过 `{$I ..\dep\Z.Define.inc}` 引用，`dep\` 内部的单元通过 `{$I Z.Define.inc}` 引用。
- 2 个 `Z.MD5_*.obj` 由 `Z.MD5.pas` 通过 `{$L}` 链接（Win32/Win64 汇编快速路径）；`.inc` 中包含的二级 include（`Z.Core.*.inc`、`Z.Cipher.imp_*.inc`、`Z.Json_*.inc`、`Z.Geometry.*.inc` 等）已全部随包，`Cant open include file` 类缺口为 0。

## 目录内容（按用途分组）

| 分组 | 主要单元 | 说明 |
|---|---|---|
| 编译开关 | `Z.Define.inc` | 平台、编译器、功能宏；所有 Z 系单元共用的定义入口 |
| Z 核心运行时 | `Z.Core.pas` + `Z.Core.*.inc`（20 个）、`Z.FPC.GenericList.pas`、`Z.Instance.Tool.pas`、`Z.IOThread.pas`、`Z.Cadencer.pas`、`Z.Notify.pas` | 基础类型、线程/原子/定时器、通用列表、对象基类 |
| 字符串与工具库 | `Z.PascalStrings.pas`、`Z.UPascalStrings.pas`、`Z.UnicodeMixedLib.pas`、`Z.MemoryStream.pas`、`Z.FragmentBuffer.pas`、`Z.HashList.Templet.pas`、`Z.ListEngine.pas`、`Z.TextDataEngine.pas`、`Z.Number.pas`、`Z.Int128.pas`、`Z.Parsing.pas`、`Z.UReplace.pas`、`Z.Expression.pas`、`Z.OpCode.pas` | 字符串/编码转换、内存流、哈希列表、表达式解析 |
| 几何与数学 | `Z.Geometry2D.pas`、`Z.Geometry3D.pas`、`Z.Geometry.Low.pas`、`Z.Geometry.*.inc` | 2D/3D 几何类型与矩形/凸包/分割运算 |
| 数据与序列化 | `Z.Json.pas`、`Z.Json_*.inc`、`Z.Delphi.JsonDataObjects.pas`、`Z.ZDB.pas`、`Z.ZDB2.pas`、`Z.ZDB2.FileEncoder.pas`、`Z.ZDB.*_LIB.pas`、`Z.DFE.pas`、`Z.Compress.pas`、`Z.LZ4_Pas.pas`、`Z.Snappy_Pas.pas` | 运行时配置、压缩、对象流与词库容器 |
| 哈希与加密 | `Z.MD5.pas`、`Z.MD5_32.obj`、`Z.MD5_64.obj`、`Z.AES.pas`、`Z.Cipher.pas` + `Z.Cipher.imp_*.inc`（21 个） | 校验与内部安全依赖 |
| 状态与异常 | `Z.Status.pas`、`Z.Status.Exception_Helper.pas` | 运行日志与崩溃转储辅助 |

> 说明：`dep\` 是中文 NLP 库的**依赖闭包快照**，不含 `src\` 中的 `Z.NLP.*`、`Z.GBK*` / `Z.FastGBK` 本体，也不含演示程序专用的 `demo\Common\NLPDemo.Kit.pas`。

## 编译时怎么设置

只需要把三个目录同时加入**单元搜索路径**（`demo\` 工程的第四个路径是 `demo\Common`）：

- Lazarus：工程的 `OtherUnitFiles` 设为 `..;..\Common;..\..\src;..\..\dep`（仓库内各 `.lpi` 已由 `demo\pmmake.pms` 生成并包含这些项）。
- FPC 命令行：`-Fu<仓库>\src -Fu<仓库>\dep -Fi<仓库>\src -Fi<仓库>\dep`（`tools\` 的 `.pas` 是 program，可直接交给 `fpc`）。
- Delphi：把 `src` 与 `dep` 加入工程 `Search Path` 或全局 Library Path（`-U`）；本仓库的 `.dproj` 不写绝对搜索路径。

## 第三方声明

`dep\` 中的 `Z.Delphi.JsonDataObjects.pas`（JsonDataObjects，MIT）、`Z.Cipher.imp_TBlowfish.inc`（mbed TLS，Apache-2.0）、`Z.Cipher.imp_TSerpent.inc`（Serpent 参考实现）、`Z.AES.pas`、`Z.MD5.pas` 的来源登记见根目录 [`THIRD_PARTY_NOTICES.md`](../THIRD_PARTY_NOTICES.md)。