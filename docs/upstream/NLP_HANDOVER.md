<!-- Operating summary carried over from nlp_test\HANDOVER.md. The paths in it
     map to the post-migration layout as:
       data\lexicon\    -> nlp_data\lexicon\
       data\corpus\     -> nlp_data\corpus\
       downloads\       -> nlp_data\raw\
       tests\tool_*.pas -> nlp_tools\tool_*.pas
       tools\*.ps1      -> nlp_tools\*.ps1
     See NLP_README.md for the current guide. -->
# HANDOVER — `nlp_test`, Chinese NLP on the Z.GBK support system

Read this first if you have none of the history. It says what exists, how to
build and run it, which data files are produced by what and in which order, what
is actually measured, and what is still a limitation. `README.md` holds the
narrative of every round; this file is the operating summary.

All paths below are relative to the project root (the folder that holds this
file). No file in this project hard-codes an absolute path.

## 1. What this is

A small, self-contained Chinese NLP stack built **on top of** the existing
`Z.GBK*` / `Z.FastGBK` / `Z.GBKMediaCenter` system: segmentation, TF-IDF
vectors, naive Bayes classification, keyword extraction, dictionary sentiment,
and a one-call facade that wires them together.

It is a *consumer* of the existing dictionaries. No new dictionary format,
no second tokenizer, no new stop-word list format. Text travels as UTF-8 bytes
everywhere; `TUPascalString` appears only at the API edge.

It is not a production NLP engine: no word-sense disambiguation, no trained
sequence model, no entity linker. The numbers in section 5 are what it honestly
achieves on public data.

## 2. Build and run

FPC / Lazarus — every project is a `.lpi`, built through `lazbuild`:

```
pwsh -File tools\gen_lpi.ps1 -All -Build      # 37 projects, regenerates .lpi too
pwsh -File tools\gen_lpi.ps1 -Only test_bayes -Build
```

Tests must be started with `tests\` as the working directory, because every
program resolves its data through `..\data\...`:

```
cd tests
pwsh -File ..\tools\run_tests.ps1 -Root ..   # all 15 test_*, writes build\run_all.log
..\build\test_bayes\test_bayes.exe            # or one at a time
```

`tools\run_tests.ps1` does **not** recompile: after editing a source file run
`gen_lpi.ps1 -Only <name> -Build` first.

Delphi 13 — standard `.dproj`, no absolute path inside:

```
cmd /c tools\build_delphi.bat                 # finds rsvars.bat itself
nlp_demo\build\bin\Win64\Release\nlp_demo.exe # cwd = project root
```

Outputs: `nlp_demo\build\dcu\...` and `nlp_demo\build\bin\Win64\Release\`.
The exe resolves its data root as `..\nlp_test`, so it must run from the project
root, not from `nlp_demo\`.

## 3. What exists

Units one level up (`..\`, the Chinese system folder, read through `-Fu..\..`):

| Unit | Role |
| --- | --- |
| `Z.NLP.Tables.pas` | Typed containers (`TNLP_CountMap`, `WeightMap`, `TextMap`, `WordSet`, `CountBag`, `WeightBag`) on `TBig_Hash_Pair_Pool<TPascalString,T_>`, plus `MaxPut_`, `NLP_SeparatorInto_`, `NLP_FlushToVariant_`. |
| `Z.NLP.Corpus.pas` | `TNLP_Lexicon` (load / dedupe / save / merge into `bigWordDict`), `TNLP_Corpus` (line and one-doc-per-file readers), `TNLP_DomainMap` (word → tag). |
| `Z.NLP.Tokenizer.pas` | Maximal match over `bigWordDict` **or** the loaded frequency table, `nkmMaxProb` dynamic programme, ASCII/number runs, full-width folding, stop words. |
| `Z.NLP.Vector.pas` | Sparse term vectors, incremental `TNLP_TFIDF`, external IDF table, cosine. |
| `Z.NLP.Bayes.pas` | Multinomial naive Bayes, Laplace smoothing, optional domain prior, model save/load. |
| `Z.NLP.Keyword.pas` | `nkmTextRank`, `nkmTFIDF`. |
| `Z.NLP.Sentiment.pas` | Dictionary scoring with negation, degree adverbs, glued compounds; `NormalizeByHits`. |
| `Z.NLP.Demo.pas` | End-to-end pipeline as a unit, so FPC and Delphi run identical code. |
| `Z.NLP.Pipeline.pas` | **Entry point.** `NLP_Pipeline_Init_` loads five tables, `SelfTest_` asserts eleven behaviours. |

Programs under `tests\` (37 `.lpi`): 15 `test_*`, 8 `tool_*`, 14 `probe_*`.
`probe_*` are diagnostics that pin library contracts (loader append semantics,
container equality, GBK edge cases, the `word<TAB>value` parse) — they are
build-and-run artifacts, not part of the deliverable API. Two of them are
intentionally un-migrated: `probe_engine` exercises the legacy Variant engine and
`probe_hash` the 64-bucket `THashList`, which is exactly the degradation the typed
containers were built to avoid.

`zsrc\` is a SHA-256 mirror of the root units, needed because FPC cannot take a
drive root as a unit path. Units inside `..\` itself are read directly, so
editing them needs no re-sync; `tools\sync_zroot.ps1` exists for the root files.

## 4. Data, and the order that produces it

Everything is UTF-8 on disk, byte for byte, CRLF-free content, huge tables sorted
so a rebuild is reproducible.

| File (under `data\lexicon\`) | Producer | Lines | Bytes | SHA-256 (16 hex) |
| --- | --- | --- | --- | --- |
| `stopwords_all.txt` | `tool_corpusimport` | 2,143 | 16,798 | `04892EBF32A0BB38` |
| `clean_stopwords.txt` | `tool_corpusclean` | 2,125 | 16,433 | `4407BFA4AB939B23` |
| `thuocl_freq.txt` | `tool_corpusimport` | 152,973 | 2,676,241 | `D2FCE167189CD698` |
| `thuocl_domain.txt` | `tool_corpusimport` | 154,557 | 3,215,451 | `416565560B0A1A28` |
| `clean_thuocl_freq.txt` | `tool_corpusclean` | 90,770 | 1,465,474 | `3767164336CDAF0A` |
| `clean_thuocl_domain.txt` | `tool_corpusclean` + `tool_batch3import` | 332,336 (12 tags) | 7,890,711 | `9B33E7A5D67C55CA` |
| `learned_sentiment.txt` | `tool_sentlearn` | 2,656 | 45,426 | `53F489145909FC7D` |
| `freq_all.txt` | `tool_freqmerge` | 840,764 | 11,785,040 | `FE633E7D5B4AF281` |
| `idf_all.txt` | `tool_idfbuild` | 170,325 | 3,468,645 | `A50707BC35A2333B` |
| `corpus_merged.txt` | `tool_lexbuild` | 195,537 | 1,724,715 | `6E2DBE448517791E` |

Order matters, and `tools\rebuild_data.ps1` enforces it (fail-fast, one log):

```
tool_corpusimport   raw downloads        -> thuocl_*, sentiment corpora, stop words
tool_corpusclean    + 6 stop lists       -> clean_* tables
tool_sentlearn      clean sentiment      -> learned_sentiment.txt
tool_batch3import   batch 3 word lists   -> ANCIENT_PERSON appended to clean_thuocl_domain
tool_freqmerge      clean_thuocl_freq + jieba dict + batch3 -> freq_all.txt
tool_idfbuild       jieba idf            -> idf_all.txt
tool_lexbuild       Dict\BIG-TEXT/BIG-KEY-> corpus_merged.txt
```

Why the order is not negotiable: `tool_corpusclean` rewrites
`clean_thuocl_domain.txt` from `thuocl_domain.txt`, which does **not** contain
`ANCIENT_PERSON`. Running the cleaner after `tool_batch3import` silently drops
253,865 ancient names and `test_domain` fails. Likewise `learned_sentiment.txt`
used to be written by the test that evaluated it, so a rebuild left a stale table
behind; it now has a real producer, step 3.

Full chain: ~135 s. On the same machine the two slowest steps were 8 minutes
(`tool_batch3import`) and 17 minutes (`tool_freqmerge`) before they moved to
typed containers.

`tool_bigwordmerge` is deliberately not part of the script: it loads
`freq_all.txt` into the in-process `bigWordDict` and writes no file.

### 4a. The extension layer (`*_ext.txt`)

The tables above are produced by the historical chain; they are large but
language-shaped, not task-shaped: 12 domain tags, sentiment weights learned by
co-occurrence, and no negation/degree words at all. So the corpus grows in a
second layer that never edits those files:

| Source (`data\lexicon_src\`) | Generator output (`data\lexicon\`) | What it is |
| --- | --- | --- |
| `sentiment_src.txt` (word\|weight\|aspect) | `sentiment_ext.txt` (word TAB weight) | hand-written sentiment words and phrases, plus `0.0` entries that zero inherited noise |
| `modifier_src.txt` (word\|neg / word\|deg\|factor) | `modifier_ext.txt` | negation and degree words with factors |
| `domain_src.txt` (word\|tag) | `domain_ext.txt` | domain terms for 19 tags, 7 of them new |
| — (union of the three) | `freq_ext.txt` | so new words win max-match instead of being cut into single characters |

`build_lex_ext.ps1` validates every line (field count, character whitelist,
score range, aspect/tag whitelist, duplicates with line numbers) and only then
writes the tables; `-Check` validates without writing. `TNLP_Pipeline.Init_`
loads the five base tables first and the four ext tables after them, using the
merge semantics that already existed (`FFreqValue.MaxPut_`, `Table.Put_`,
line append) — so a missing ext file is a no-op and the ext counts show up in
`TNLP_PipelineLoad` (`FreqExt/DomainExt/SentimentExt/ModifierExt`).

Two rules make the extension actually bite, and both are library-level, not
data-level:

1. **A new word must enter `bigWordDict`.** Adding `态度生硬` to the frequency
   table is not enough: `nkmMaxProb` still prefers two known single characters
   over one low-frequency word. `freq_ext.txt` is therefore also merged into
   `bigWordDict` through `FDomainLex.MergeIntoBigWord_()`, the same path domain
   terms use.
2. **Inherited noise has to be zeroed, not deleted.** `learned_sentiment.txt`
   carries function words and measure nouns (`了 +0.62`, `一直 +1.59`,
   `整个 +1.43`) because they co-occur with reviews. The ext table re-declares
   them as `0.0` (later value wins) so the base file stays untouched and the
   change is reversible. The rule is generic: every single-character entry is
   zeroed unless it is a real one-character sentiment word, plus a whitelist of
   high-frequency nouns and phrases.

Measured with `nlp_lex_audit.exe` over `corpus\eval_sentiment.txt` (115 dev),
`corpus\eval_sentiment_holdout.txt` (44 held out) and `corpus\eval_domain.txt`
(88 topic sentences), each run twice, once against a mirror root that has only
the five base tables (`-base`):

| Metric | base | + ext |
| --- | --- | --- |
| sentiment dev accuracy | 48.7% | 97.4% |
| sentiment holdout accuracy | 43.2% | 61.4% |
| topic top1 | 20.5% | 94.3% |
| topic token tagging rate | 16.3% | 48.0% |

The dev number is fitted by construction; the holdout number is the honest one,
and it was used once to derive the single-character rule — treat it as a
diagnostic, not a clean estimate. Remaining holdout errors are long negative
sentences diluted into the neutral band by the plain-sum scorer in
`Sentiment.Analyze_` (`Score` sum, 0.6 threshold), which is a model change, not
a corpus one.

To add words: edit the source file, run `build_lex_ext.ps1` (it will refuse
duplicates), rerun `nlp_lex_audit.exe` both ways, repack
(`pack_nlp_data.exe ... lexicon,corpus`) and rebuild 589 with `-Repack`.

## 5. What is measured

`test_*`, all 15 PASS, ~128 s total, single-threaded, on an ordinary desktop CPU:

| Test | Asserts |
| --- | --- |
| `test_tokenizer` | segmentation, full-width folding, stop words |
| `test_seg_maxprob` | greedy vs max-probability difference, compounds, frequencies |
| `test_vector` | cosine ordering, external IDF table effect |
| `test_bayes` | 3-class classification, model round trip bit-close |
| `test_keyword` / `test_keyword_idf` | TextRank and TF-IDF keywords |
| `test_sentiment` | polarity, negation, degree, glued compounds |
| `test_corpus` | lexicon round trip, loader append contract |
| `test_domain` | 332,336 words, 12 tags, tag lookups, unknown word |
| `test_sentiment_eval` | Bayes **89.90%** on 1,000 held-out reviews; 20-word seed lexicon 20.90% (reported, not hidden) |
| `test_clean_eval` | Bayes **86.90%**, +prior 86.60%, learned lexicon **81.20%**, normalised **82.60%**, 7/7 |
| `test_news_cls` | 10-class THUCNews, leakage-audited, term-only **81.20%**, +domain prior **82.60%**, TF-IDF centroid **74.80%**, 8/8 |
| `test_pipeline` | facade self-test, 11/11 |
| `test_demo` | end-to-end, 10/10 (FPC run of the same unit the Delphi exe runs) |

Leakage audit inside `test_news_cls`: documents are selected by a deterministic
FNV-1a hash bucket, not by file position (the head of the published test file
overlaps the train file); identical texts are de-duplicated. Result:
`dup-exact 0 (0.0%)`, `dup-prefix 41 (8.2%)`, clean subset 459/500 (91.8%),
and the clean subset scores within one point of the full set.

Container work, measured rather than assumed (`probe_perf`):

| step | before | after |
| --- | --- | --- |
| `LoadFreqFile_`, 840k lines | 9.42 s | 2.61 s (0.58 s is the file read) |
| `test_idf` | 357.7 s | 7.8 s |
| `test_keyword_idf` | 348.8 s | 8.0 s |
| `test_news_cls` | 425.2 s | 20.6 s |
| `test_clean_eval` | 128.0 s | 25.4 s |

Delphi 13 side: 195,118 lines, 0 errors, ~14.3 s; `nlp_demo.exe` runs
`demo 10/10` and `pipeline 11/11`, exit 0.

## 6. Defects this project found and fixed

Library side (fixed at the source, never worked around):

1. `Z.PascalStrings.GetText` tagged UTF-8 bytes as CP936.
2. `TListPascalString.LoadFromStream` (FPC) did not strip the UTF-8 BOM.
3. `Z.UPascalStrings`: `TUPascalString -> AnsiString` re-encoded through CP936.
4. `Z.FastGBK.InitFastGBKThread` indexed a byte-only cache with a code point.
5. `{$RESOURCE}` is empty under FPC; resources now link from windres objects.
6. `THashList.Create` fixes 64 buckets and never rehashes — never build a large
   table with it (`SetHashBlockCount` clears first).

Design constraints that look like defects and are not:

- `TNLP_Corpus.LoadLines_` **appends**; callers must clear the list between files
  (`probe_load` pins this).
- `TPascalString.GetString(b, e)` is **left-closed, right-open**; the tab trick
  `GetString(1, k)` is correct, `GetString(1, k - 1)` drops a byte and silently
  cuts CJK characters in half — this cost a day and is now pinned by
  `probe_lexfile`.
- `TBig_Hash_Pair_Pool` key equality is **ASCII case-insensitive** (`Same`,
  `FastHashPPascalString`). Keys that differ only in ASCII letter case merge.
- `Double(Int64)` in FPC is a reinterpret cast; `Ln(Double(v))` yields NaN.
- In Delphi 13 a method implementation must not repeat `overload`, an ordinary
  function must repeat it everywhere, `Format`'s `array of const` rejects
  `TPascalString`, and `TPascalString`/`TUPascalString` never convert implicitly.

## 7. Known limitations, stated on purpose

1. **`learned_sentiment.txt` is noisy.** It is a log-odds ratio over 1,100
   positive and 1,100 negative reviews, so common nouns pick up polarity
   (`经济 +4.44`, `学校 +3.93`, `产品 +2.56`). It reaches 81% on review-length
   text and is unreliable on a single short sentence; `test_sentiment` uses the
   curated 20-word lexicon for those assertions, not this table.
2. **`thuocl_freq.txt` has no `长江大桥`.** `南京市 / 长江 / 大桥` is the
   documented expectation; the upstream list carries `长江` and `大桥` separately.
   Data decision, not a tokenizer defect.
3. **`freq_all.txt` lost a third of its lines once** (1,037,109 → 840,764) when
   the merge input changed; the old content is not recoverable (no VCS) and the
   current file is rebuilt from the sources that remain. Two funNLP name corpora
   are downloaded but not merged.
4. **`Z.GBKMediaCenter` and `Z.GBKVec` still use `THashList` / `THashVariantList`.** That is
   their serialised `*.BuildIn` format and their public fields; converting them
   would change the on-disk dictionary format for every existing project.
5. **`Z.NLP.Demo.pas` keeps one `THashTextEngine` path** on purpose, as a
   regression pin that the legacy engine still handles non-ASCII segments.
6. **No CRF/NER, no semantics.** Domain tags are table lookups; the "domain prior"
   is a likelihood bias, not a model feature.

## 8. Reproduce the whole thing

```
cd tests                                        # working dir matters
pwsh -File ..\tools\gen_lpi.ps1 -All -Build     # expect built=37 failed=0
pwsh -File ..\tools\run_tests.ps1 -Root ..      # expect ran=15 failed=0
pwsh -File ..\tools\rebuild_data.ps1 -Root ..   # expect 7 steps, failed=0, ledger printed
cmd /c ..\tools\build_delphi.bat                # expect 0 errors
..\nlp_demo\build\bin\Win64\Release\nlp_demo.exe  # expect demo 10/10, pipeline 11/11
```

After a rebuild, all ten tables in section 4 must match the listed sizes and
hashes; if one moved, the cause is almost always an input in `downloads\`.

## 9. When something breaks, look here first

- Did a table change size? `build\rebuild_data.log` (per-step exit code and
  output) and the ledger the script prints at the end.
- Did a test fail? `build\run_all.log` (sections by `==== <name> exit=`),
  then `build\<name>\run.out` for the detail.
- Did a build fail? `build\build.log`, last 20 lines; FPC occasionally reports
  `Internal error 200510011` in `zsrc\Z.Core.BigList.inc`, which is transient —
  rebuild the same project once.
- Does a number look wrong? Re-measure before believing a document, including
  this one: `data\lexicon\*.txt` is the truth for sizes, `build\*\run.out` for
  scores.

## 10. Cross-platform compile matrix (whole library, not a probe)

Every `Z.NLP*.pas` is compiled on its own on 11 targets; see `NLP_XPLAT_REPORT.md`
for the findings and `NLP_XPLAT_MATRIX.md` for the per-unit table. Scripts live in
`nlp_tools`: `xplat_matrix_win.ps1` (FPC), `xplat_matrix_delphi.ps1` (dcc32/dcc64),
`xplat_matrix_delphi_x.ps1` (dccaarm/dccaarm64/dcciosarm64/dcclinux64/dccosx*),
`xplat_matrix_posix.sh` (FreeBSD / Linux FPC, `own` or `shared` cache) and
`xplat_report.ps1` (folds the CSVs into one table).

Two units carry an explicit platform declaration:

- `Z.NLP.DataPack.pas` - real port. Windows-only calls (`FindResource`,
  `GetCommandLineW`, `GetCurrentProcessId`, `GetTickCount`, `RT_RCDATA`) are
  replaced by a `TResourceStream` probe, `ParamStr`, a tick tag, Z.Core
  `GetTimeTick` and a local `NLP_RT_RCDATA`. Builds on every Delphi target;
  FPC keeps an explicit stub because FPC has no dotted RTL unit names.
- `Z.NLP.DemoUI.pas` - guard is `{$IF DEFINED(FPC) OR NOT DEFINED(MSWINDOWS)}`:
  VCL only exists on Delphi/Windows, every other target compiles the stub.

If a unit fails with `Z.Core.BigList.inc(144) Compilation raised exception
internally`, that is the compiler aborting mid-write: the half-written .ppu
poisons every later unit that loads it. Clear the cache directory and rebuild -
the posix matrix script now does this automatically and reports
`retried after internal exception`.

### 10.1 Runtime probe: three platforms, one digest

`nlp_test\xplat\nlp_xplat.pas` prints every number the library computes for a
fixed corpus, plus one FNV digest over all of them. Windows x64 (FPC), FreeBSD
15.1 (FPC 3.2.3) and Debian arm64 (FPC 3.2.2) now agree line for line and report
`DIGEST A8D28A64` / `RESULT PASS`. Four things had to be fixed before that
digest meant anything:

- **`cwstring` on unix** - without it `DefaultSystemCodePage` stays 646,
  `TEncoding.Default` decodes UTF-8 corpus text as Latin-1 and every Chinese
  character becomes junk, so segmentation silently returns zero tokens. Add
  `cwstring` to the program's `uses`; no library change needed.
- **Digest over UTF-8, not raw bytes** - `SystemString` is `AnsiString` on FPC,
  so its bytes follow the host code page: Windows keeps CP936, unix keeps UTF-8.
  Hashing raw bytes gave two different digests for identical output. `Add_`
  now routes through `UnicodeString` and hashes UTF-8.
- **Dictionary search must include the `gbk` subdirectory** - `Z.FastGBK`
  looked only at `$Z_GBK_DIR`, the exe directory and the cwd, so a staged layout
  with `gbk\` beside the binary found nothing and the cache stayed empty (again:
  zero tokens, no error). It now follows the same order as `Z.GBKMediaCenter`:
  `$Z_GBK_DIR`, exe, `exe\GBK`, `exe\gbk`, cwd, `cwd\GBK`, `cwd\gbk`.
- **Nothing may overwrite the mirror's includes** - `xplat_stage.ps1` used to
  copy `<core-lib>\*.inc` over the copies in `nlp_test\zsrc`, which is a few revisions
  older and ships its own `Z.Core.pas`. Mixing the new include with the old
  unit fails on ARM64 with nine `Identifier not found "FTrack_Queue"` errors.
  The stage now takes the mirror's includes first and fills gaps only.

Also: never leave `.ppu` / `.o` files inside a source tree. A stale
`Z.Core.ppu` in `zsrc` made six units die with `Internal error 200510011` while
the same units compiled fine everywhere else; deleting 74 artefacts fixed it.

### 10.2 Rebuild command that actually replaces the binary

`fpc` wants `-FE<dir>` and `-FU<dir>` joined, not a separate argument. Passing
`-FE`, `<core-lib>\...\out_win` makes fpc treat the directory as a source file
(`Only one source file supported`) and drop the new exe in the current directory,
leaving the old binary in place — this produced two false "the patch did not
work" conclusions.

```powershell
$fpc = '<Lazarus>\fpc\3.2.2\bin\x86_64-win64\ppcx64.exe'
& $fpc -Mdelphi -O- -B -FuX:\Chinese\nlp_test\zsrc -FuX:\Chinese -FuX:\ObjectData `
       -FiX:\Chinese\nlp_test\zsrc -FiX:\Chinese `
       -FUX:\Chinese\nlp_test\xplat\units_win -FEX:\Chinese\nlp_test\xplat\out_win `
       -kX:\Chinese\nlp_test\build\res\fastgbk_res.obj `
       -kX:\Chinese\nlp_test\build\res\gbk_res.obj <core-lib>\Chinese\nlp_test\xplat\nlp_xplat.pas
```

`-O-` is not optional for FPC 3.2.2/3.2.3: at the default `-O2` it aborts
instantiating `TBigList<T_>` at `Z.Core.BigList.inc(144)`.

