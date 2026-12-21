# tools —— 上游命令行工具（8 个）

本目录是母体 `<core-lib>\Chinese\nlp_tools\` 中 8 个 `tool_*.pas` 的源码副本，它们是构建 `nlp_data\` 词表与语料时实际使用的离线批处理工具。**它们不是程序库的一部分，仓库里只保存源码、不提交编译好的 exe。**

| 文件 | 用途（摘自源码头注释） |
|---|---|
| `tool_corpusimport.pas` | 把下载的公开语料转换成库可加载的资源（全程 UTF-8 字节域处理） |
| `tool_corpusclean.pas` | 清洗、蒸馏语料，产出停用词 / THUOCL 词频 / THUOCL 领域词 / 情感正负语料等 `clean_*.txt` |
| `tool_batch3import.pas` | 导入第三批资源：funNLP 30wdict / httpcws_dict 词表与 Ancient_Names_Corpus_25W 繁体人名语料，合并进 `lexicon\freq_all.txt` |
| `tool_freqmerge.pas` | 把 `clean_thuocl_freq.txt` 与 jieba 风格大词典的词频合并成 `lexicon\freq_all.txt` |
| `tool_idfbuild.pas` | 把 jieba 的 IDF 表（约 25 万行）转成 `word<TAB>weight` 的 `lexicon\idf_all.txt` |
| `tool_lexbuild.pas` | 把中文支持系统 `Dict\BIG-TEXT` / `Dict\BIG-KEY` 的词表转成 UTF-8 词表（用法 `tool_lexbuild [cap]`，输出到 `nlp_data\lexicon`） |
| `tool_sentlearn.pas` | 从清洗后的评论语料学习加权情感词表，产出 `lexicon\learned_sentiment.txt` |
| `tool_bigwordmerge.pas` | 把合并后的高频词表 (84 万词) 灌入 GBK 侧的 BigWord 词典并报告增长与分词效果 |

## 怎么编译

它们都是 `program` 形式的 `.pas` 文件（不是 `.lpr`，也不在 `demo\pmmake.pms` 的发现范围内），FPC 可以直接编译。在仓库根目录：

```powershell
fpc -Fu src;dep -Fi src;dep -FU Temp\tools -FE Temp\tools tools\tool_corpusclean.pas
```

本次发布已在临时目录用 FPC 3.2.2 逐一试编：**8/8 编译通过**（未纳入 pmmake 门禁）。

## 说明

- 上游 `nlp_tools\` 中还有 `.lpi`（Delphi 期生成的工程文件，搜索路径指向已经不存在的 `..\nlp_test\...`）、`*.ps1` 数据重建脚本（如 `rebuild_data.ps1`、`build_lex_ext.ps1`）以及若干 `probe_*`/`bench_*` 开发探针，本次均未收进仓库。
- 运行这些工具会对 `nlp_data\` 写入，使用前请备份数据目录。