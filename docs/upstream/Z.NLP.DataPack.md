# Z.NLP.DataPack —— 把 nlp_data 压缩后打进 exe

NLP 启动前必须读 `nlp_data`（词表、IDF、情感表、语料）。这个单元把这套数据**打包成
一个 ZDB 容器、整包 zlib 压缩、作为 RCDATA 资源链进 exe**，程序启动时**在后台线程里**
解压解包到本地缓存，再把 `Z.NLP.Env` 的根指向那里。效果是：**exe 单独拷到空目录双击
即可用，旁边一个数据文件都不用放，窗口也不用等解包。**

```pascal
Application.Initialize;
Application.CreateForm(TMainForm, MainForm);   // 窗口先出来
NLP_Boot_Begin_Auto_('');                        // 后台解压解包
Application.Run;                                 // 用 TTimer 轮询进度
```

不想自己管进度就仍然一行同步启动：

```pascal
NLP_Boot_('');                                   // 有内嵌包就解包并接管根目录
```

---

## 1. 为什么是「解包到缓存」而不是「内存挂载」

三条都是实测结论，不是想当然：

1. **NLP 的每个加载器都按物理路径开文件。** `Z.NLP.Bayes` 走 `TStringList.LoadFromFile`，
   `Z.NLP.Correct` 走 `TFileStream`，`Z.NLP.Corpus` 走目录扫描，`Z.NLP.Keyword` /
   `Z.NLP.NewWord` 同样。它们不经过任何容器抽象，虚拟文件系统对它们透明不了。
2. **`Z.ZDB` 自带的 `TestFileInDB` 是坏的。** 它把 md5 表建成 `name -> md5`，却拿 `md5`
   当 key 去查，于是对完美包也逐文件报 `not md5 Verify`，返回值恒为 0。所以本单元
   不用它做校验，改为「解包后逐文件比 size + MD5」（`NLP_Pack_Self_Test_`）。
3. **`TFileIO.AddSearchObj` 挂物理目录不产生可读文件。** 挂上之后
   `FileIOStreamExists('a.txt')` 仍返回 FALSE，也就是说 MediaCenter 的门面不足以当作
   数据根。于是不做「文件系统门面」，老老实实解包到磁盘。

解包一次、之后命中缓存，是这三条约束下最短的路径：冷启动一次 I/O，热启动零 I/O，运行
期全部是本地真实文件。如果连这一次解包都不想要（数据在共享盘、或开发期随时改），用
`NLP_Boot_Ex_(dsDirectory, 目录)` 就地读，库不会复制任何文件。

---

## 2. 三种来源，任选其一

数据从哪来由调用方决定，库不替用户猜（除了 `dsAuto`）：

| 选择 | 它做什么 | 什么时候用 |
|---|---|---|
| `dsEmbedded` 内嵌包 | 用编进 exe 的包，解到缓存后用 | 要做到「exe 拷走就能跑」，程序旁不放任何数据文件 |
| `dsPackFile` 包文件 | 给一个 `.zdb` 路径，先解到缓存再用 | 数据要能单独更新、不想重编 exe；一个包给多个程序共用 |
| `dsDirectory` 数据目录 | 直接指向一个现成目录，就地读 | 开发期随时改数据；数据本来就在共享盘上；不想多占一份磁盘 |
| `dsAuto` 自动 | 有内置包用包，否则交给 `Z.NLP.Env` 找磁盘 | 兼容老代码，也是 `NLP_Boot_` 的默认行为 |

```pascal
NLP_Boot_Ex_(dsDirectory, '<workspace>');                       // 就地用目录
NLP_Boot_Ex_(dsPackFile, '<workspace>\data.zdb');                  // 用包文件
NLP_Boot_Ex_(dsPackFile, '<workspace>\data.zdb', '<workspace>');   // 换缓存根
NLP_Boot_Ex_(dsEmbedded, '');                                   // 用 exe 里那份
NLP_Boot_('');                                                  // 自动
```

运行中换来源：先 `NLP_Boot_Forget_`，再 `NLP_Boot_Ex_`（demo 589 第三页就是这么做的）。

启动时直接指定，不用重编——`NLP_Boot_` 自己解析这几个开关，所以**任何只调用过
`NLP_Boot_` 的程序都自动支持**：

```
app.exe --nlp-data=<workspace>\nlp_data      目录，就地读，不复制
app.exe --nlp-pack=<workspace>\data.zdb     包文件，先解到缓存
app.exe --nlp-embed                      强制用 exe 自带的包
app.exe --nlp-cache=<workspace>             改缓存根（默认 %LOCALAPPDATA%\Z.NLP.DataPack）
```

`=` 可以换成空格；路径带空格时加双引号。开关优先于内置包：给了 `--nlp-data` 就不会再去解包。

一个附带好处：**包文件字节和内嵌包相同时指纹相同**，于是共用同一个缓存目录。注意压缩
之后「同内容、不同形态」不再共用——压缩包和裸包字节不同，指纹就不同，各自解一次。

三种来源结束后 `TNLP_Boot_Stat.Kind` 分别是 `bkEmbedded_*` / `bkPackFile_*` /
`bkDirectory`，`Source` 与 `Arg` 记录这次到底选了什么，`Codec` 记录包是怎么压的，界面和
日志都可以直接读。

---

## 3. 压缩：整包 zlib，而不是逐文件压

**先说结论：容器本身一点没压。** `Z.ZDB.FilePackage_LIB.pas` 里每个文件项都经过全局钩子
`FP_EncryptStream` / `FP_EncryptStream` 原样 `CopyFrom`，两个钩子默认是直通实现，所以
`nlp_data.zdb` = 34,878,029 字节，比源目录 34,857,232 字节还多一点（多了索引和名字表）。
几百 MB 的 exe 就是这么来的。

**压缩放在容器外面，整包压一次。** 三万字表内部全是高频重复词形，整包压比分文件压更划算
（跨文件共享字典），实现也只有一处。

可选算法都来自 核心库现成的库：`<core-lib>\Z.MemoryStream.pas` 的 `TMS64` 提供自描述接口
`SelectCompressStream(scm, src, dst)` 写 1 字节方法号，`SelectDecompressStream(src, dst,
var scm)` 自动识别，枚举是 `TSelectCompressionMethod`；ZLIB 走 Delphi 原生
`TCompressionStream`（zlib DLL），速度是原生的。同一份 33.2 MB 数据实测七种算法：

| codec | 产物 | 压缩比 | 打包 | 解压 |
|---|---|---|---|---|
| `scmZLIB`（默认） | 11.3 MB | 2.96x | 3,468 ms | **328 ms** |
| `scmZLIB_Fast` | 12.7 MB | 2.62x | 1,125 ms | 406 ms |
| `scmZLIB_Max` | 11.1 MB | 2.99x | **16,219 ms** | 407 ms |
| `scmDeflate` | 16.3 MB | 2.04x | 2,593 ms | 2,766 ms |
| `scmBRRC` | 22.5 MB | 1.48x | 6,781 ms | 6,641 ms |
| `scmLZ4` | 17.2 MB | 1.94x | **609 ms** | 297 ms |
| `scmSnappy_Pas` | 19.6 MB | 1.70x | 641 ms | 344 ms |

选 `scmZLIB`：`ZLIB_Max` 多省 0.2 MB 却要多花 13 秒，不值；`Deflate` / `BRRC` 是纯 Pascal
实现，解压要 2.7–6.6 秒，冷启动不可接受；`LZ4` 留给「打完就走、不在乎体积」的构建。

容器格式（压缩包）：

```
'NLPZDB01' (8 字节魔数) | 方法号 1 字节 | 原长 8 字节 | zlib 数据
```

- **向后兼容**：裸容器首字节是 ZDB 头，永远撞不上魔数。没有魔数就按「未压缩」走老路径，
  老工具产出的包继续能读。
- `scmNone` 打包时直接产出裸容器，和以前完全一致。
- 解压**落到临时文件**再解包，而不是解进内存：带 `raw\` 的全量包是半 GB，内存扛不住。
  临时文件在 `finally` 里删掉。
- 压缩包读取走文件流直读；裸包才整包读进 `TMemoryStream64`。

`NLP_Pack_Is_Compressed_` / `NLP_Pack_Codec_Text_` / `NLP_Pack_Embedded_Codec_Text_`
让你在运行时问出「这个包压没压、用什么压的」，界面直接显示。

---

## 4. 后台解包：窗口先出来，进度看得见

冷启动解压 + 解包 25 个文件约 590 ms（旧未压缩包 240 ms）。600 ms 没有窗口，用户会以为
程序没启动。所以启动改成异步：

```pascal
NLP_Boot_Begin_Auto_('');        // 立刻返回；和 NLP_Boot_ 同一套来源判定
// 主线程用 TTimer 每 120 ms 问一次
if NLP_Boot_Busy_ then
    StatusBar.Text := Format('%d%% %s', [NLP_Boot_Progress_, NLP_Boot_Progress_Text_])
else if not Ready then
  begin
    Ready := TRUE;
    ok := NLP_Boot_Wait_;        // 取结果、释放线程
    Enable_Run_Button_(ok);
  end;
```

| 函数 | 作用 |
|---|---|
| `NLP_Boot_Begin_(Source, Arg, Cache)` | 起工作线程，立即返回 |
| `NLP_Boot_Begin_Auto_(Cache)` | 同上，来源按「命令行开关 → 内嵌包 → 磁盘」判定 |
| `NLP_Boot_Busy_: Boolean` | 线程还在跑？**已结束但没 Wait 的算不忙** |
| `NLP_Boot_Progress_: Integer` | 0–100：解压 2→40，逐文件 40→95，收尾 100 |
| `NLP_Boot_Progress_Text_` | 一行中文，如「解包 13/25：clean_stopwords.txt」 |
| `NLP_Boot_Wait_: Boolean` | 阻塞到结束、取返回值、释放线程；主线程在这之前别碰流水线 |

线程体只调 `NLP_Boot_Ex_`，同步和异步是同一份实现，不存在两套逻辑走偏的问题。

进度在实测里是连续的：`0 → 2（解压数据包…） → 57（8/25） → 68 → 75 → 86 → 100（解包完成）`。

---

## 5. 目录、指纹与缓存

```
%LOCALAPPDATA%\Z.NLP.DataPack\
    11799502-C5D2B968\          <- 一个包一个目录，名字就是指纹
        .nlp_pack               <- 标记：写成就代表这套数据是完整的
        lexicon\  corpus\       <- 原样还原的目录树
```

- **指纹** = 包字节数 + 全内容 FNV-1a 32 位，写成 `<size>-<hex8>`（例：
  `11799502-C5D2B968` 就是 11.3 MB 那个压缩包）。数据换了，指纹就变，落到新目录；旧目录
  不受影响，想清就清。
- **中断安全**：解包先写 `<dir>.tmp`，全部写完才改名成正式目录，最后写标记文件。进程
  被 kill 在半路，留下的只是 `.tmp`（或没有标记的目录），下次启动判定无效、重解。
- **多程序共享**：同一份数据打出来的包指纹相同，几个 exe 共用同一个缓存目录，磁盘上
  只有一份 33 MB。
- `NLP_Boot_` 可以重复调用，第二次看到缓存有效就直接返回，不做任何 I/O。**失败的 boot
  不缓存**：之前一次没找到数据，把包补上再启动照样能起来。

`TNLP_Boot_Stat` 会把这次启动发生了什么说清楚（`Kind` / `Pack_Bytes` / `Pack_Key` /
`Codec` / `Extract_MS` / `Files` / `Bytes` / `Data_Root` / `Cache_Dir` / `Error`），
`Kind` 的取值对应：没有包也没数据 / 这次解包了 / 命中缓存 / 有包但解包失败 /
没有包但磁盘上有数据。

---

## 6. API

| 函数 | 作用 |
|---|---|
| `NLP_Pack_Build_(SrcDir, OutFile, Filter='*.*'; Codec_=scmZLIB): Integer` | 把目录（含子目录）打成单个容器并压缩，返回文件数，失败 -1。跨目录同名文件直接拒绝（-1），不会静默丢文件 |
| `NLP_Pack_Extract_(PackFile, DestDir, var Files, var Bytes): Boolean` | 容器还原成目录树（压缩包自动解压），文件数/字节数按实际走目录数出来，不信容器自报 |
| `NLP_Pack_Extract_Stream_(Stream, DestDir, var Files, var Bytes)` | 同上，但源是内存流——内嵌资源走的就是这条路 |
| `NLP_Pack_Self_Test_(SrcDir, PackFile, Filter): Integer` | 打成包、再解包、逐文件比 size + MD5，返回校验通过数，第一处不一致返回 -1 |
| `NLP_Pack_Is_Compressed_(File): Boolean` | 这个包是不是压缩包（看魔数） |
| `NLP_Pack_Codec_Text_(File)` / `NLP_Pack_Embedded_Codec_Text_` | `zlib` / `lz4` / `snappy` / `deflate` / `brrc` / `none` |
| `NLP_Pack_Embedded_Exists_: Boolean` | 本 exe 里有没有 `NLP_DATA_PACK` 资源 |
| `NLP_Pack_Embedded_Key_: SystemString` | 内嵌包的指纹，没有包返回空串 |
| `NLP_Boot_(Cache_Dir=''): Boolean` | **同步入口**：先看命令行开关（`--nlp-*`），有就按它；否则有内置包用包，再否则交给 `Z.NLP.Env` 找磁盘 |
| `NLP_Boot_Ex_(Source, Arg, Cache_Dir='')` | 明确指定来源：目录 / 包文件 / 内置包。运行中换来源前先 `NLP_Boot_Forget_` |
| `NLP_Boot_Begin_` / `NLP_Boot_Begin_Auto_` / `NLP_Boot_Busy_` / `NLP_Boot_Progress_` / `NLP_Boot_Progress_Text_` / `NLP_Boot_Wait_` | 后台解包那一组，见第 4 节 |
| `NLP_Switch_Parse_(CmdLine, var Source, var Arg, var Cache)` | 解析 `--nlp-data` / `--nlp-pack` / `--nlp-embed` / `--nlp-cache`，返回是否找到来源指令 |
| `NLP_Pack_File_Key_(File)` | 算一个包文件 `<size>-<fnv32>` 指纹，和内置包同一套算法 |
| `NLP_Data_Source_Text_(S)` | `auto` / `embedded` / `pack-file` / `directory`，给日志和状态栏用 |
| `NLP_Boot_Stat_: TNLP_Boot_Stat` | 上次 boot 的明细 |
| `NLP_Boot_Forget_` | 忘掉上次 boot，让下一次重跑（demo 演示「冷/热」两条路径时需要） |
| `NLP_Boot_Banner_: SystemString` | 一行启动横幅，带压缩比，可直接写日志或状态栏 |
| `NLP_Pack_Default_Cache_Dir_` | 默认缓存根，`%LOCALAPPDATA%\Z.NLP.DataPack`，profile 不可用时退到 temp |
| `NLP_Pack_Measure_(Dir, var Files, var Bytes)` | 数一个目录的文件数与字节数（不把 `.nlp_pack` 算进去） |

`NLP_Boot_` 的判定顺序：有内嵌资源 → 解包/命中缓存并 `NLP_SetDataRoot_`；没有资源 →
交给 `Z.NLP.Env` 自己按老规矩找磁盘上的 `nlp_data`（此时 `Kind = bkExternal`，行为和
不装这个单元完全一样）。也就是说，**引入这个单元不会破坏已有的「外置数据」部署方式。**

---

## 7. 打包 CLI：`pack_nlp_data.exe`

`<core-lib>\Chinese\nlp_tools\pack_nlp_data.dpr` 编译出 `<demos>\Binary\pack_nlp_data.exe`：

```
pack_nlp_data.exe <dataRoot> <outFile> [subdirs] [-codec=zlib|zlib_fast|zlib_max|lz4|snappy|none]
    subdirs 默认 lexicon,corpus
```

流程：把选中的子目录拷到临时 staging → `NLP_Pack_Build_` → `NLP_Pack_Self_Test_` 回读
校验 → 打印 codec、压缩比、解包耗时。工具本身只做一件事：**把一个目录打进一个压缩文件**；
打哪个目录、打到哪、带哪些子目录、用什么 codec，全是命令行参数，工具不预设。默认
**排除 `raw\`**：那 506 MB 是原始语料，运行时没有任何加载器读它；要全量就把 `raw` 写进
第三个参数（589 打包台左栏的「连 raw\ 一起打（全量，约 540 MB）」就是这个开关）。

实测（数据源 `<core-lib>\Chinese\nlp_data`，共 171 文件 539.8 MB）：

| 项 | 数字 |
|---|---|
| 参与打包 | 25 个文件 / 34,857,232 字节（`lexicon` 13 个 30.8 MB + `corpus` 12 个 2.4 MB） |
| 产出 | `nlp_data.zdb` 11,799,502 字节 / 3,953 ms（codec zlib，2.95x） |
| 回读校验 | 25 个文件 MD5 全一致，解包 672 ms |

对照：不压缩时 34,878,029 字节 / 234 ms。

---

## 8. 链进 exe：资源那一步

```
pack_nlp_data.exe  ->  nlp_data.zdb            11.3 MB（压缩后）
nlp_pack.rc        ->  NLP_DATA_PACK RCDATA "nlp_data.zdb"
brcc32 nlp_pack.rc ->  nlp_pack.RES            11,799,593 字节
dpr 里 {$R 'nlp_pack.res'}                     编进 exe
```

`NLP_Pack_Resource_Name = 'NLP_DATA_PACK'` 必须和 `.rc` 第一字段一致，类型是
`RT_RCDATA`。`<demos>\_589_NLP_PackDesk\build_589.ps1` 把整条链串起来了，加 `-Repack`
就从 `<core-lib>\Chinese\nlp_data` 重新生成包；不加就复用已有 `.RES`，只重编代码。

压缩前 exe 40.3 MB，压缩后 **18.3 MB**（省 22 MB）。

---

## 9. 编译期与运行期踩过的坑

| 现象 | 原因 | 处理 |
|---|---|---|
| 解出 0 个文件、`ok=True files=0` | 自写的 `Extract_Field_` 丢了库里 `ExportTo` 开头的 `umlCreateDirectory`，字段目录从未创建，`EFCreateError` 被末尾的「解包完成：0 个文件」覆盖 | 补 `ForceDirectories(ToDir_)`；异常单独存 `G_Last_Item_Error` |
| `codec=unknown` | `TSelectCompressionMethod` 默认 4 字节宽，`fs.Read(scm, 1)` 只填 1 字节，剩 3 字节是垃圾 | 先读到 `Byte` 再 `TSelectCompressionMethod(b)` |
| 解压后 0 字节 | 压缩端结束时流游标在末尾，直接 `SelectDecompressStream` 读到空 | 解压前 `Position := 0` |
| 编译报 `E2033 TSearchField_ and TFieldSearch` | 本单元 `uses` 顺序把 `TItemSearch`/`TFieldSearch` 解析成 `Z.ZDB.ObjectData_LIB` 的同名 record | 显式写 `Z.ZDB.TItemSearch`，并 uses `Z.ZDB.ItemStream_LIB` |
| 后台进度停 0、`Busy` 永远真 | `NLP_Boot_Busy_` 只看线程对象非空，而对象要到 `Wait` 才释放 | 改成 `(G_Async <> nil) and not ...Finished` |
| 第二次 boot 直接返回、什么都没做 | `G_Booted` 一旦置真就永久短路，一次失败把后续全堵死 | 只在 **`Kind_Usable_`** 为真时短路 |
| 打包工具一直报 `packed 24 / verified 25` | Delphi 把函数 `Result` 当 var 参数传出去时**静默丢掉写入值** | 先写局部变量再赋值给 Result |
| 主窗体不显示、进程退出码 0、什么都没画 | `F := TForm.Create(...)` 之后 `Application.MainForm` 仍是 nil | 必须用 `Application.CreateForm` |
| 中文在运行期变乱码 | 源文件存成了 ANSI | 每个 `.pas` / `.dpr` 写成 UTF-8 **带 BOM** |
| `DirectoryExists` / `DeleteFile` 编译报歧义 | Z 库有同名 deprecated 版本 | 显式写 `System.SysUtils.` 前缀 |

---

## 10. 边界

- **包是只读的。** 运行期数据改动不会回写 exe。要改数据 → 重新打包 → 重新编译（或改用
  外置包 + `NLP_Boot_` 指定缓存目录）。
- **每份包占一份磁盘缓存**（33 MB）。同一指纹的多个程序共享一份；改过数据就是新指纹、
  新目录，旧的不会自动删，需要自己清 `%LOCALAPPDATA%\Z.NLP.DataPack`。
- **压缩只对整包做**，解包时整包解压到临时文件再展开，所以**不支持**从压缩包里随机读单个
  文件。真需要逐文件随机访问，得走另一条路（`<core-lib>\ObjectData\Z.ZDB2.FileEncoder.pas` 的
  分块并行压缩 + MD5 元数据），代价是容器格式整体换掉。
- **`raw\` 默认不打。** 需要全量时显式把 `raw` 写进 `subdirs`，压缩后仍有百 MB 级。
- **同名文件跨目录**会被拒绝打包（`-1` + `Status_` 说明是哪两个）。
