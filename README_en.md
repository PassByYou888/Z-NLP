# Z-NLP

> **Z-series open-source navigation**: this project is part of the Z-series open-source ecosystem. Project entry [zpascal.net/capabilities.html?cat=voice](https://zpascal.net/capabilities.html?cat=voice) · Capability and download overview [zpascal.net](https://zpascal.net/) · Desktop workbench [Z-Studio](https://zpascal.net/zstudio.html) · GitHub [@PassByYou888](https://github.com/PassByYou888) · Feedback [Issues](https://github.com/PassByYou888/Z-NLP/issues)

> Chinese version: [README.md](README.md) | English version: [README_en.md](README_en.md)

> **Development philosophy: human-centered, AI-assisted.** All of Lao Zhang's projects follow this principle: without AI, people can still competently take over and continue the existing development. For example, you can take a repository's code and carry on development completely independently of AI, relying on the source code, documentation and standard engineering workflows; AI is a force that accelerates development, not a barrier to taking over a project.

> A pure Object Pascal (**Free Pascal 3.2.2 / Lazarus 4.8, verified**) toolkit for **Chinese natural language processing**: segmentation, normalisation and spelling correction, PII masking, keywords, extractive summary, sentiment, similarity, search, Naive Bayes classification, new-word discovery, a structured parsing suite (`Z.NLP.Parse.*`) that reads free text as entities / fields / tables / rules, and the GBK pinyin / simplified–traditional layer.
>
> The repository ships the complete 30 Chinese units, the dependency closure (`dep\`), **89 Lazarus/FPC demo desks** (`demo\`), 8 command-line tools (`tools\`), ready-to-run lexicons and corpora (`nlp_data\`), and needs no C library or external DLL.

GitHub: <https://github.com/PassByYou888/Z-NLP> ｜ Chinese version: [README.md](README.md) ｜ for AI: [llms.txt](llms.txt)

---

## What this repository is for

`Z-NLP` targets engineering problems of the kind "turn Chinese text into a computable, structured result". There is no large language model, no neural network and no GPU: everything is dictionary + statistics + rules + finite-state scanning, suited to **offline, embeddable, explainable and reproducible** Delphi / Lazarus programs.

```mermaid
flowchart LR
    T["Chinese text"] --> N["Normalisation and correction"]
    N --> S["Segmentation and stop-word filtering"]
    S --> K["Keywords and summary"]
    S --> E["Sentiment and similarity"]
    S --> B["Naive Bayes classification"]
    S --> P["Parse suite: entities / fields / tables"]
```

### Typical uses

- **Text analysis desk**: Chinese word segmentation, stop-word filtering, keyword extraction (TF-IDF / weighted tables), extractive summary, sentence/document sentiment scoring, cosine similarity between two texts, exact full-text search.
- **Cleaning and governance**: full-width/half-width and whitespace normalisation, typo correction, masking of phone numbers / ID numbers / e-mails / licence plates / names, de-duplication, new-word discovery.
- **Structured extraction**: `Z.NLP.Parse` locates and normalises 15 kinds of atoms (date, time, amount, percentage, quantity, duration, range, phone, ID, order number, e-mail, URL …), turns pasted tabular text into rows and cells, extracts named fields from declarative patterns, and induces patterns from a handful of positive/negative examples.
- **Classification and tagging**: Naive Bayes text classification (optionally with the domain lexicon as a prior), domain / industry tag maps.
- **Data packaging**: `Z.NLP.DataPack` bundles lexicons, corpora and demo resources into one zlib pack with a header and checksums.
- **GBK family**: GBK pinyin encoding, simplified/traditional/Hong-Kong conversion, BigKey/BigWord large dictionaries, GBK media lexicon.

### What it is not

- Not an LLM: no generation, no open-domain dialogue or reasoning; not a deep-learning framework (no embedding training, no Transformer).
- Sentiment, classification and summary quality depends on the lexicons and corpora. The bundled data are **demo-grade** (see `nlp_data\` and `docs\upstream\`), not industry-tuned production corpora.
- No legal, medical or financial advice; the industry demo desks are examples of text extraction and rule matching.

---

## Unit map (`src\`)

The 30 units in `src\` fall into six groups. The token basics group cleans and segments raw text; statistics and models provide keywords, summaries, sentiment, similarity, search, classification and new words; corpus and packaging cover lexicons, typed tables, data packs and data-root resolution; the `Z.NLP.Parse` suite reads free text as entities, fields, tables and rules; and the GBK family supplies pinyin, simplified/traditional conversion and large dictionaries. Their layers are shown below.

```mermaid
flowchart TD
    TEXT["Chinese text"] --> BASE["Token basics: Normalize / Correct / Mask / Tokenizer"]
    BASE --> STAT["Statistics and models: Keyword / Summary / Sentiment / Vector / Search / Extract / Bayes / NewWord"]
    BASE --> PARSE["Parse suite Z.NLP.Parse: entities / fields / tables / rules"]
    STAT --> PIPE["One-stop facade Z.NLP.Pipeline"]
    PARSE --> PIPE
    DATA["Corpus and packaging: Corpus / Tables / DataPack / Env"] --> PIPE
    GBK["GBK family: pinyin / conversion / dictionaries / media lexicon"] --> BASE
```

**Token basics**: `Z.NLP.Tokenizer.pas` does Chinese segmentation (dictionary + statistics + new-word fallback); `Z.NLP.Normalize.pas` normalises text (full-width/half-width, whitespace, invisible characters, unified forms); `Z.NLP.Correct.pas` corrects typos and confusable characters with context constraints; `Z.NLP.Mask.pas` masks PII such as phone numbers, ID numbers, e-mail addresses and licence plates.

**Statistics and models**: `Z.NLP.Bayes.pas` is Naive Bayes text classification; `Z.NLP.Vector.pas` builds sparse term vectors and computes similarity; `Z.NLP.Keyword.pas` extracts keywords (TF-IDF / weight maps); `Z.NLP.Sentiment.pas` scores sentiment and polarity from lexicons; `Z.NLP.Summary.pas` produces sentence-level extractive summaries; `Z.NLP.Search.pas` provides exact text search; `Z.NLP.Extract.pas` pulls structured fields (keywords, summary, classification aids) out of free text; `Z.NLP.NewWord.pas` mines candidate new words with two statistics.

**Corpus and packaging**: `Z.NLP.Corpus.pas` reads and writes corpora and lexicons; `Z.NLP.Tables.pas` provides typed table containers (no Variant anywhere); `Z.NLP.DataPack.pas` is a zlib data pack with a header and checksums for single-file distribution of lexicons, corpora and resources; `Z.NLP.Env.pas` resolves the data root by walking up from the exe or working directory looking for `nlp_data\` (`NLP_DataRoot_`, `NLP_SetDataRoot_`, `NLP_DataPath_`); `Z.NLP.Pipeline.pas` is the one-stop facade `TNLP_Pipeline` (tokenise, keywords, sentiment, similarity, classify) plus `NLP_Pipeline_SelfTest_`.

**Parse suite `Z.NLP.Parse`**: `Z.NLP.Parse.pas` is the facade (a single `uses Z.NLP.Parse` is enough); `Z.NLP.Parse.Core.pas` holds shared types and language knowledge; `Z.NLP.Parse.Atom.pas` provides position-anchored scanners for 15 atom kinds in Chinese and English; `Z.NLP.Parse.Match.pas` handles token-aware candidates, gazetteer lookup, validation and overlap resolution; `Z.NLP.Parse.Pattern.pas` is a small declarative pattern language; `Z.NLP.Parse.Schema.pas` extracts named fields with one rule per field; `Z.NLP.Parse.Table.pas` turns pasted tabular text into rows and cells; `Z.NLP.Parse.Induce.pas` induces rules and patterns from a few positive and negative examples. A piece of free text can take four paths at once inside the parse suite and finally converge into fields and rules:

```mermaid
flowchart LR
    T["Free text"] --> A["Atom scan: 15 entity kinds"]
    T --> S["Field schema: one rule per field"]
    T --> G["Tabular text: rows and cells"]
    T --> E["Positive and negative examples: rule induction"]
    A --> M["Candidate match and overlap resolution"]
    S --> M
    M --> OUT["Entities / fields / tables / rules"]
    G --> OUT
    E --> OUT
```

**GBK family**: `Z.GBK.pas`, `Z.FastGBK.pas`, `Z.GBKBig.pas`, `Z.GBKVec.pas` and `Z.GBKMediaCenter.pas` together provide GBK pinyin encoding, simplified/traditional/Hong-Kong conversion, BigKey/BigWord dictionaries, GBK vector queries and the GBK media lexicon.

Design details are in `docs\upstream\NLP_README.md`, `docs\upstream\Z.NLP.DataPack.md` and `docs\upstream\Z.NLP.Parse.md`.

---

## Minimal usage

Put `src\` and `dep\` on the unit search path (FPC: `-Fu<repo>\src -Fu<repo>\dep -Fi<repo>\src -Fi<repo>\dep`; Lazarus `OtherUnitFiles`; Delphi `-U`). A console program:

```pascal
program znlp_hello;
{$MODE DELPHI}
{$CODEPAGE UTF8}
uses SysUtils, Z.Core, Z.PascalStrings, Z.UPascalStrings, Z.NLP.Pipeline;

var
  P: TNLP_Pipeline;
begin
  P := TNLP_Pipeline.Create;
  try
    if P.Init_ = 0 then Halt(1);              // empty argument = let Z.NLP.Env search upward for nlp_data\
    WriteLn('ready=', P.Ready_);
    WriteLn('tokens=', string(P.TokenizeText_('自然语言处理让中文文本变成结构化数据')));
    WriteLn('polarity=', string(P.Polarity_('这家店的服务很好，环境也不错')));
    WriteLn('score=', P.Score_('这家店的服务很好，环境也不错'));
  finally
    P.Free;
  end;
end.
```

Compiled with FPC 3.2.2 at the repository root and run, the measured output is:

```text
ready=TRUE
tokens=自然语言处理 中文 文本 结构化 数据
polarity=positive
score= 1.4213860000000000E+000
```

Notes:

- `TNLP_Pipeline.Init_` loads `stopwords_all.txt`, `freq_all.txt`, `clean_thuocl_domain.txt`, `idf_all.txt`, `learned_sentiment.txt` (and optional `*_ext.txt`) from `nlp_data\lexicon\`; a zero count in the report means that resource was not loaded; `Init_` never fails hard. `NLP_SetDataRoot_('<workspace>')` sets the data root explicitly.
- Other entry points: `Z.NLP.Parse` (`NLP_Take_`, `NLP_Take_All_`, `NLP_Take_Field_`, `NLP_Take_Table_`), typed tables in `Z.NLP.Tables`, pack I/O in `Z.NLP.DataPack`, search in `Z.NLP.Search`, training/classification in `Z.NLP.Bayes`.

### Build and run the demos

`demo\pmmake.pms` is a PascalMake (pmmake 1.1) script: `discover` finds the 89 `.lpr` files under `demo\`, generates/corrects the `.lpi`, outputs to `demo\Binary\` and intermediates to `demo\Temp\` (both ignored by `.gitignore`).

```powershell
pmmake demo\pmmake.pms                                  # generate / correct project files
pmmake --build-tree=demo --jobs=8 --mode=Release        # build all 89 demos (Win64, Release)
xcopy /E /I /Y GBK demo\Binary\GBK                      # put the GBK dictionaries beside the exe (needed by _516 etc.)
demo\Binary\_501_NLP_TextLab.exe --selftest             # drive one desk, writes selftest.txt / result.csv / run.log
```

- Any `demo\_5xx_*\*.lpi` can also be opened directly in Lazarus; its `OtherUnitFiles` is already `..;..\Common;..\..\src;..\..\dep` with no absolute path.
- Every demo supports `--selftest` (drives the window and writes a check list) and a screenshot switch (`--shot=<file>` or `--selftest.png`, depending on the desk).

### Command-line tools

The 8 `tools\tool_*.pas` are the upstream offline builders for lexicons and corpora. They compile directly with FPC (see [tools/README.md](tools/README.md)); all 8 compiled in this release and they are not part of the pmmake gate.

---

## Project status and boundaries

**What was actually verified in this release** (raw records in `source-data\verification\summary.md`):

- CodeBuilder exported 616 files into the release tree: `directives bad 0 / errors 0 / RESULT SUCCESS`; a second run changed 0 files (idempotent).
- PascalMake baseline: 89/89 demos `build ok`, 0 failed (8 jobs, 164.3 s).
- PascalUnitRewriteTool: **no rename** in this round (no new prefix was specified by the owner, so all units keep their `Z.*` names). An empty-rule model was run with PRP over a copy of the release tree: 580 files byte-identical, only `_504_TriageForm.pas` received a UTF-8 BOM (+3 bytes). That state was applied to the tree and a **clean second full rebuild passed 89/89** (137.6 s).
- 9 representative `--selftest` runs with the exes built from this repository: `_501` 17/17, `_502` 11/11, `_516` 16/16, `_531` 63/63, `_540` 89/89, `_583` 92/92, `_586` 100/100, `_589` 72/72 all PASS; `_530` is 56/57 (see below). 516 of 517 checks passed.
- All 8 `tools\` programs compile with FPC 3.2.2.

**Known boundaries and issues**:

- `_530_NLP_ResumeDesk --selftest` reports 56/57 in a clean checkout: the one failure `source.file` is the demo's own hard-coded assertion that the default corpus file is the exe-side `_530_NLP_ResumeDesk_resumes.txt`; in a clean tree `LoadDefault` falls back by design to `nlp_data\corpus\resume_demo\resumes.txt` (as here). The other 56 checks (12 candidates, 8 columns, sorted scores …) pass. The demo source was not modified.
- `_516_NLP_SentimentDesk` and others need `GBK\CharDict.BuildIn` beside the exe for the full dictionary tokenizer; after copying the repo `GBK\` to `demo\Binary\GBK\` it passes 16/16 (15/16 without it, with a WARN).
- Only **Windows x64 + FPC 3.2.2 + Lazarus 4.8** was tested; Delphi (Win32/Win64), Linux and macOS were not. `.lpi` files are generated by pmmake; no `.dproj` is shipped.
- The parent's Delphi VCL demo set (`<demos>\NLP_Demo`, 89 desks) is **not** included; the repository carries the 89 Lazarus/FPC desks only.
- The parent's `nlp_data\raw\` (~506 MB raw downloaded corpora), `Dict\` (~295 MB dictionaries) and `*.OXC` prebuilt packs are not included; `nlp_data\` carries the lexicons and demo corpora only.
- `Z.NLP.Parse.*` has its own compatibility/boundary notes in the parent handover documents (`docs\upstream\NLP_HANDOVER.md`, `docs\upstream\Z.NLP.Parse.md`); compiling the 8 Parse demos and passing 583/586 self-tests is not a completeness guarantee for arbitrary text.
- The 9 images in `demo\screenshots\` come from this release's exes: the PNG was written by the demo self-test and converted to JPG with the Z MemoryRaster raster library (`<temp>\png2jpg\png2jpg.exe`, quality 85). For UI-text screenshots the JPGs (about 1.6 MB in total) are larger than the PNGs (about 0.57 MB), which is expected.

---

## Algorithms, copyright, patents and licenses

- `Z.NLP.*`, `Z.GBK*` and `Z.FastGBK` are original implementations by the project author; the algorithms used (TF-IDF, Naive Bayes, cosine similarity, sentence scoring …) are public statistical/rule methods, not patent-pool standards.
- Third-party provenance in `dep\` is recorded in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md): `Z.Delphi.JsonDataObjects.pas` (JsonDataObjects, MIT), `Z.Cipher.imp_TBlowfish.inc` (mbed TLS Blowfish, Apache-2.0 port), `Z.Cipher.imp_TSerpent.inc` (Serpent reference port), `Z.AES.pas` (optimised from the original work of EldoS / Alexander Ionov), `Z.MD5.pas` assembly (based on public work of Peter Sawatzki / Maxim Masiutin).
- Lexicons and corpora: see "About the data" above and `docs\upstream\NLP_CORPUS_LOADING_REPORT.md`; the original licences of the public dictionaries follow their upstream projects.

---

## License

The root [LICENSE](LICENSE) is the **MIT License** (as fixed when the repository was created). Third-party and data notices are in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

---

## Dependencies and repository layout

Folders are laid out by responsibility; the contents and size of each are listed below.

- `src\` — the Chinese NLP and GBK library: 30 `.pas` files (25 `Z.NLP.*` including the 8-unit `Z.NLP.Parse` suite, 4 `Z.GBK*` and `Z.FastGBK`) plus `GBK.RES`, `FastGBK.RES`, `GBK.rc` and `FastGBK.rc`; 34 files, about 20,608 lines, 2.5 MB.
- `dep\` — minimal compile-time transitive closure of the Z base library: 40 `.pas`, 48 `.inc` and 2 `.obj` (`Z.MD5_32.obj`, `Z.MD5_64.obj`); 90 files, 4.8 MB; grouping and provenance are in [dep/README.md](dep/README.md).
- `demo\` — 89 Lazarus/FPC demo desks (`_501`–`_589`, each with `.lpr`, `.pas`, `.lfm` and `.lpi`), `Common\NLPDemo.Kit.pas` and inspection scripts, the `pmmake.pms` build script and `screenshots\`; 441 source files (including 89 `.lpi`), 9.1 MB.
- `tools\` — 8 upstream command-line tools `tool_*.pas` that build the lexicons and corpora; 8 files, 1,475 lines, documented in [tools/README.md](tools/README.md).
- `nlp_data\` — runtime data root: `lexicon\` (18 tables, 30.8 MB, including `freq_all.txt`, `idf_all.txt`, `clean_thuocl_*.txt`, `stopwords_all.txt`, `learned_sentiment.txt`), `corpus\` (84 corpus/demo documents, 54.4 MB, including `industry\`, `contract_demo\`, `resume_demo\`), `lexicon_src\` (7 source files); 109 files, 85.2 MB.
- `GBK\` — 16 GBK `*.BuildIn` dictionaries (pinyin, simplified/traditional, CharDict and so on), 4.8 MB; demos expect a copy beside the exe.
- `docs\` — 8 parent-project documents (`upstream\NLP_README.md` and others) plus [docs/README.md](docs/README.md), 0.2 MB.
- `source-data\` — the CodeBuilder config actually used for this release, the PRP identity job and `.OX2` models, build and verification records; see [source-data/README.md](source-data/README.md).

**Compiler and platform**: verified on Windows Server 2025 x64 with FPC 3.2.2 + Lazarus 4.8 (`lazbuild`) for all 89 demo desks. The units are written in Delphi syntax mode (`FPC_DELPHI_MODE`) and contain `{$IFDEF FPC}` / `MSWINDOWS` / `POSIX` branches, but **Delphi, Linux and macOS were not compiled or run in this round**.

**About the data**: `nlp_data\lexicon\` was cleaned and merged by the `tools\` scripts from public resources (THUOCL, the jieba dictionary and IDF table, funNLP 30wdict / httpcws_dict, a personal-name corpus … see the header comments of each `tool_*.pas`); `nlp_data\corpus\` holds project-built or cleaned demo/self-test corpora. The parent's ~506 MB raw download corpus and the `Dict\` dictionaries are not shipped. Third-party provenance is listed in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

---

## Technology Systems

Classified by source files:

- NLP & Chinese Processing (S11)
- Core Library (S01)

---

## Code Statistics

- Code lines (non-empty, non-comment): 345,152
- Physical lines: 418,964
- Code files: 389
- Language breakdown: Pascal 344,293 (99.8%); Shell/Bat/PS 616 (0.2%); C# 243 (0.1%)
- Counting rules: code lines are non-empty, non-comment lines; binaries and form/project descriptor files are excluded.

---

## Hypothetical AI Regeneration Cost Estimate

> Note: This repository was not necessarily written entirely by AI; much of the code may be human-written. The figures below are only a hypothetical budget for regenerating the entire codebase with AI from scratch, not actual expenses. Based on December 2026 API list prices (1 USD ≈ 7.1 CNY), assuming daytime work (no DeepSeek off-peak discount) and, based on statistical estimates, an average of 3 or more failed attempts per project; here we conservatively assume 3 failures (1 success + 3 failed retries = 4 attempts in total), with 5x source tokens for input and 2x for output per attempt, excluding caching and Batch discounts.
>
> No project is conjured out of thin air: every project is built through repeated failures, setbacks, and retries, which is the normal way an AI agent develops software. Before agents and the AI era became mainstream, the author also frequently overturned his own designs and architectures; each overturn was a step forward, and each overturn meant starting over from scratch. Traces of this evolution can be seen in projects such as ZServer4D and in the path from ZNet to ZNetV2.

- Source size: about 4,169,981 tokens (estimated at 3.34 characters/token)
- Estimated token consumption: about 83,399,620 input tokens, about 33,359,848 output tokens
- DeepSeek (deepseek-v4-pro daytime): about ¥1,651 ($233)
- Claude (Claude Sonnet 5.5/5.6): about ¥3,553 ($500)
- GPT (GPT-6.2 Sol): about ¥3,553 ($500)

---

## All demo screenshots

These 9 screenshots were written by the exes built from this repository (`pmmake --mode=Release`) while running `--selftest`; the PNG was converted to JPG and stored in `demo\screenshots\`.

**1. `_501_NLP_TextLab` — text lab**: opens the corpus, segments each document, shows keywords, sentiment and the detail pane; filter, delete, clear/reload and CSV export; self-test 17/17.

![_501_NLP_TextLab](demo/screenshots/_501_NLP_TextLab_screen.jpg)

**2. `_502_NLP_ClassifyDesk` — classify desk**: Naive Bayes classification with domain-lexicon prior and score display; self-test 11/11.

![_502_NLP_ClassifyDesk](demo/screenshots/_502_NLP_ClassifyDesk_screen.jpg)

**3. `_516_NLP_SentimentDesk` — sentence-level sentiment curve**: one long review scored sentence by sentence and drawn as bars around a zero line with an adjustable neutral band; self-test 16/16 (needs `GBK\` beside the exe).

![_516_NLP_SentimentDesk](demo/screenshots/_516_NLP_SentimentDesk_screen.jpg)

**4. `_530_NLP_ResumeDesk` — resume matching desk**: one JD against twelve resumes, five scores (cosine, mandatory coverage, nice-to-have, years …) adding up to 100; self-test 56/57 (see "Known boundaries").

![_530_NLP_ResumeDesk](demo/screenshots/_530_NLP_ResumeDesk_selftest.jpg)

**5. `_531_NLP_ContractDesk` — contract clause audit desk**: eight contracts split into clause sentences and checked against eight mandatory clause classes; self-test 63/63.

![_531_NLP_ContractDesk](demo/screenshots/_531_NLP_ContractDesk_selftest.jpg)

**6. `_540_NLP_HazardDesk` — safety hazard reporting and grading desk**: 24 synthetic shift-leader reports from 14 locations of one plant, classified into hazard families and graded major/medium/minor with actions; self-test 89/89.

![_540_NLP_HazardDesk](demo/screenshots/_540_NLP_HazardDesk_selftest.jpg)

**7. `_583_NLP_ParseLab` — parse knowledge desk** (the `Z.NLP.Parse` facade): one text, four readings — 15 atom kinds with normalised values, field patterns, table column semantics, custom rule hits; self-test 92/92.

![_583_NLP_ParseLab](demo/screenshots/_583_NLP_ParseLab_selftest.jpg)

**8. `_586_NLP_InduceDesk` — template induction desk**: learns reusable extraction rules/patterns from a few "text => value" positives and negatives; self-test 100/100.

![_586_NLP_InduceDesk](demo/screenshots/_586_NLP_InduceDesk_selftest.jpg)

**9. `_589_NLP_PackDesk` — data pack self-test desk**: the program folder holds no data directory, yet six tables load from one zlib pack with a header written beside the exe; self-test 72/72.

![_589_NLP_PackDesk](demo/screenshots/_589_NLP_PackDesk_selftest.jpg)

> The names and self-test entry points of the other 80 desks are in the `.lpr` header comment of each `demo\_5xx_*\` folder; they are built by the same `demo\pmmake.pms`.

---

## About the author

Lao Zhang (PassByYou888), author of the Z-family Object Pascal open-source libraries. <https://github.com/PassByYou888>

<!-- ZMODELS:START -->
## Available Models (ModelScope PassByYou888)

The local models used by this project are hosted by [PassByYou888](https://www.modelscope.cn/organization/PassByYou888) on ModelScope (1 applicable models). See [MODELS.md](MODELS.md) for each model's role in this project, upstream origin, license and download command. Web archive: [zpascal.net/models.html](https://zpascal.net/models.html).

Applicable models: `bge-large-zh-v1.5-gguf`
<!-- ZMODELS:END -->
