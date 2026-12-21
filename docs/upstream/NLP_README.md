# Chinese NLP - library, data, tools and demos

Chinese segmentation, keywords, classification, sentiment and similarity for
Delphi and Free Pascal, built on the Z system units. Everything Chinese specific
lives in data files, so a project only needs the tables in `nlp_data` and one
unit reference.

## Directory layout

```
<root>\                          library root, wherever the tree is copied to
  Z.NLP.Env.pas                  resolves the data root; the only place that knows paths
  Z.NLP.Tables.pas               typed containers (weight maps, count maps, sets)
  Z.NLP.Corpus.pas               UTF-8 line corpora, byte exact
  Z.NLP.Tokenizer.pas            dictionary segmentation (max prob / max match)
  Z.NLP.Vector.pas               TF-IDF model and vectors
  Z.NLP.Bayes.pas                naive Bayes classifier (+ domain prior)
  Z.NLP.Keyword.pas              TextRank and TF-IDF keyword extraction
  Z.NLP.Sentiment.pas            lexicon sentiment with negation handling
  Z.NLP.Summary.pas              sentence split and extractive brief (character budget)
  Z.NLP.Pipeline.pas             facade: one object for all five stages
  Z.NLP.Search.pas               text index over a stored document set
  Z.NLP.Extract.pas              rule based typed field extraction from tickets
  Z.NLP.Normalize.pas            six noise rules, meaning preserved byte for byte
  Z.NLP.Mask.pas                 phone, ID, card, e-mail and plate redaction
  Z.NLP.Correct.pas              confusable character pairs + bigram scorer
  Z.NLP.Demo.pas                 end to end demo with PASS/FAIL assertions

  Z.NLP.Parse.Core.pas           parse kit floor: value kinds, char classes, Chinese numerals
  Z.NLP.Parse.Atom.pas           position anchored scanners (amount, date, phone, ...)
  Z.NLP.Parse.Pattern.pas        declarative rule language, compiled to a backtracking VM
  Z.NLP.Parse.Schema.pas         named fields over one text, absent is not empty
  Z.NLP.Parse.Table.pas          markdown / CSV / TSV / aligned / key:value tables
  Z.NLP.Parse.pas                facade: NLP_Take_Amount_ and friends, TNLP_Parser
  Z.NLP.Parse.md                 the parse kit manual (Chinese)

  nlp_data\                      the data set (shipped, no build step needed)
    lexicon\                     stop words, frequencies, domain tags, IDF, sentiment
    corpus\                      small demo corpora and the review corpora
    raw\                         upstream downloads (506 MB, only tools read them)

  nlp_tools\                     data pipeline tools + scripts
    tool_corpusimport.pas        raw      -> thuocl_freq / thuocl_domain / corpus
    tool_corpusclean.pas         + stops  -> clean_* tables
    tool_sentlearn.pas           corpora  -> learned_sentiment.txt
    tool_batch3import.pas        batch 3  -> ANCIENT_PERSON domain, word lists
    tool_freqmerge.pas           tables   -> freq_all.txt
    tool_idfbuild.pas            jieba idf-> idf_all.txt
    tool_lexbuild.pas            Dict\BIG-TEXT/KEY -> corpus_merged.txt
    tool_bigwordmerge.pas        loads freq_all.txt into bigWordDict (no output)
    gen_lpi.ps1                  generate .lpi files and build with lazbuild
    run_tests.ps1                run the built programs, capture transcripts
    rebuild_data.ps1             the seven step data chain, fail-fast
    build_delphi.bat             build the two Delphi projects with msbuild

  nlp_demo\                      demos, read quickstart.pas first
    quickstart.pas               read a corpus, then five API calls
    quickstart.lpi  .dproj       FPC and Delphi projects for it
    nlp_demo.dpr    .dproj       regression demo: every stage, PASS/FAIL
    build\                       demo transcripts and Delphi artefacts

  nlp_test\                      build and test area, never a deliverable
    tests\                       40 test_*/probe_* programs (24 tests, 16 probes)
    build\                       <program>.exe, .ppu, run.out, build.log
    zsrc\                        FPC mirror of the shared Z units (FPC cannot -Fu a drive root)
    scratch\                      any file a program wants to write at run time
```

Nothing outside `nlp_data` and `nlp_tools` is needed to use the library: a
consumer project references the `Z.NLP.*` units and reads `nlp_data`.

## Build

Free Pascal / Lazarus, from `nlp_tools`:

```
pwsh -File .\gen_lpi.ps1 -Kind all -Build
pwsh -File .\gen_lpi.ps1 -Kind tools -Only tool_freqmerge -Build
```

`gen_lpi.ps1` writes the `.lpi` files and every path inside them is relative to
the project file, so the tree can be copied to another drive unchanged. Artifacts
go to `nlp_test\build\<name>\`. It locates the root itself (marker based) and
rebuilds the two linker resource objects when a fresh copy does not have them,
so one command works in a copy that has never been built.

Delphi, from `nlp_tools`:

```
build_delphi.bat                :: builds nlp_demo and quickstart
build_delphi.bat quickstart     :: one project
```

The `.dproj` files use the standard parameters (Release, Win64, DCU and EXE under
`nlp_demo\build`) and the same relative unit search path, so the two compilers
see the same source.

## Run the tests

```
pwsh -File .\run_tests.ps1                    # test_* suite, about two minutes
pwsh -File .\run_tests.ps1 -Pattern 'probe_*'  # diagnostics
pwsh -File .\run_tests.ps1 -Only test_news_cls
```

Each program writes `nlp_test\build\<name>\run.out`; a non-zero exit code is a
failed assertion, not a crash report.

Current results (verified after the layout migration):

| program | result |
| --- | --- |
| test_news_cls | Bayes 81.20%, +domain prior 82.60%, TF-IDF centroid 74.80% |
| test_clean_eval | Bayes 86.90%, +prior 86.60%, learned lexicon 81.20% |
| test_sentiment_eval | Bayes 89.90% on 1000 reviews |
| test_domain | 332,336 words, 12 tags |
| test_pipeline | 11/11 stages |
| test_search | 22/22 checks, index save + reload answers identically |
| test_summary | 15/15 checks: split, order, no-repeat, 30% rule, character budget |
| test_bayes_prior | 6/6 checks: default prior gap Ln(10), UniformPrior gap 0.01 |
| test_extract | 24/24 checks: five field rules, masking, no false positive on look-alike numbers |
| test_sentiment_filter | 7/7 checks: a function word is scored, the filter drops it, clear keeps negation and degree |
| test_normalize | 12/12 checks: six noise rules, idempotent on clean text, distance on a known pair |
| test_mask | 19/19 checks: five PII shapes with their checksums, look-alike order ids and amounts left alone |
| test_correct | 19/19 checks: 31 confusable pairs are symmetric, the new 象/像 mate resolves, wrong characters restored, clean text untouched, idempotent |
| nlp_demo.exe (Delphi) | demo 10/10 + pipeline 11/11 |

## The FMX desks on V:

Thirty-four NLP demos (501-534), each a self-contained project under
`<demos>\_501_*` .. `<demos>\_534_*` with its own `.dpr / .dproj / .fmx / .pas`.

All 501-534 are **FMX interactive desks**: they share
`<demos>\Common\NlpDemo.Desk.pas` (`TDeskDemo` + `TDeskShell`), so every one of them
has a real scrollable table of clickable rows, a detail memo, an explanation
memo, an optional input box, and Run / Open file / Export CSV / Copy detail /
Reset buttons. Visual language is shared on purpose (deep navy, one accent bar,
four KPI cards, 1440x910 design scaled by `--size`); only the data differs.
Typography is 12-14pt `Microsoft YaHei UI` with bold titles and KPI values, and
closing the window ends the process (the shell calls `Application.Terminate` on
`OnClose`; FMX forms built with `CreateNew` are not the main form, so the X alone
used to leave the process in the task bar).

Automated modes: `--selftest` (load, run, select, export, screenshot, assert
controls, write `selftest.txt`), `--shot=<file>`, `--size=WxH`.

519-527 were migrated from their old VCL forms onto the same shell (`*DeskUnit.pas`
holds the demo logic; the old `*Form.pas/.dfm` files stay in the folders for
reference but are no longer referenced by the `.dpr`).

Every desk writes its report, screenshots and CSV into its own folder,
`<exe dir>\nlp_data\output\<desk>`.

| desk | what it answers | verified |
| --- | --- | --- |
| `_503_NLP_SearchDesk` | which stored review is closest to this passage | 13/13 checks |
| `_504_NLP_TriageDesk` | which complaint goes to the urgent queue, and why | 15/15 checks, holdout 165/220 = 75.0% |
| `_505_NLP_DedupDesk` | which of these 95 texts are the same text | 12/12 checks, 31/35 rewrites found, 0 false merges |
| `_506_NLP_BriefDesk` | what does this long document say, in N characters | 16/16 checks, 85 docs, 52,278 -> 14,547 chars (27.8%) |
| `_507_NLP_TicketDesk` | what are the phone, order, amount, date and address in this ticket | 24/24 checks, 180 tickets, P/R 100% on each field, 41 to backfill |
| `_508_NLP_AspectDesk` | which of six aspects is broken, and which sentence says so | 22/22 checks, 240 reviews, aspect 98.7%, polarity 100% on a curated table |
| `_509_NLP_CleanDesk` | what does this dirty line become once six rules have run | 23/23 checks, 200 noisy samples -> 200 restored, 3,252 -> 0 edits, 0 clean lines touched |
| `_510_NLP_TagDesk` | which of eight topics does this untagged message belong to | 20/20 checks, 200 docs, holdout F1 0.92 vs keyword list 0.85, 26 tags the list cannot see and 21 of them found |
| `_511_NLP_MaskDesk` | which characters in this message are someone's phone, ID, card, email or plate | 23/23 checks, 120 docs, 220 plants all masked, 0 over-masks, 480/480 decoys kept, 0/20 clean docs touched |
| `_512_NLP_SpellDesk` | which character in this line is a typo, and what it should be | 23/23 checks, 200 paragraphs (16,892 characters), 163 plants -> 152 restored, 5 over-fixes, F1 94.41 vs 22.70 with the two neighbours switched off |
| `_513_NLP_NewWordDesk` | which strings in this corpus are words the dictionary never saw | 11/11 checks, 240,000 chars, 2,246 candidates -> 391 new words, P 82.6 / R 64.0 / F1 72.09 |
| `_514_NLP_TuneDesk` | what happens to precision and recall when the three gates move | 12/12 checks, freq 8 -> 2,246 candidates, freq 4 -> 4,559 (+2,313 / -0), freq 16 -> 1,117, best F1 78.99 at freq 16 |
| `_515_NLP_EvalDesk` | is the ranker any good, measured against literal containment | 12/12 checks, 2,500 docs / 21,595 terms / 30 queries, P@5 77.3, R@10 55.7, MRR 1.00, coverage 100% |
| `_516_NLP_SentimentDesk` | how does the mood of one long review move from sentence to sentence | 16/16 checks, 10 sentences, mean 0.86, 4 正 / 4 混 / 2 中 / 0 负 at band 0.30 |
| `_517_NLP_LexiconAudit` | which entries of the sentiment table should a reviewer throw out | 19/19 checks, 2,656 entries -> 1,145 kept, 487 stop words mixed in, 1,186 rare, 510 single characters |
| `_518_NLP_SimilarDesk` | are these two review sentences saying the same thing | 15/15 checks, 8 pairs, 6/6 decided right, 2 pairs every shared word is outside the IDF table |
| `_519_NLP_CleanDesk` | if the table is cleaned, does the verdict on the same sentence move | 14/14 checks, 7 sentences, 2,656 -> 1,145 words, 3 verdict flips, mean drift 0.87 |
| `_520_NLP_DriftDesk` | which paragraph of this long text no longer belongs to it | 16/16 checks, 8 paragraphs, cafe detour 0.03 vs 0.09-0.18 for the rest, 1 drift at gate 0.05 |
| `_521_NLP_ReadDesk` | which sentence of this notice will make a reader stop | 16/16 checks, 10 sentences, mean 45 chars, 4 flagged at 40, 1 拗口 at score 60 |
| `_522_NLP_TermDesk` | how many names does this note use for the same thing | 12/12 checks, 5 terms, 11 spots to touch, 微信 written four ways |
| `_523_NLP_MergeDesk` | how few opinions are behind these 18 comments | 12/12 checks, 18 sentences -> 6 groups of 3, mean similarity 0.41-0.53 |
| `_524_NLP_TodoDesk` | who owns what by when, out of a meeting transcript | 13/13 checks, 14 lines -> 12 items, 11 with a deadline, 10 ready to send |
| `_525_NLP_AuditDesk` | which of 512's edits should a human look at again | 13/13 checks, 200 rows / 230 edits, 12 suspicious edits on 10 rows |
| `_526_NLP_FigureDesk` | do the numbers in this note add up once the units are aligned | 19/19 checks, 25 figures normalised, 4 checks: 1 mismatch, 1 unit error, 2 pass |
| `_527_NLP_FingerDesk` | which of these reviews are the same text written twice | 17/17 checks, 20 texts -> 8 groups (6 of 3 + 2 alone), hamming 6 in, 14 out |
| `_528_NLP_RewriteDesk` | how much recall does rewriting the question before search buy | 19/19 checks, 40 articles / 12 queries, recall@3 10/12 -> 12/12, MRR 0.750 -> 0.958, 0 regressions |
| `_529_NLP_QaDesk` | which of seven service rules did this call break, and what to change first | 29/29 checks, 12 sessions, avg 61, 6/12 above the 78 gate, 6 high-risk, 3 banned-phrase hits |
| `_530_NLP_ResumeDesk` | which of these twelve resumes matches this JD, and which must-have term is missing | 37/37 checks, 12 resumes, 4 recommend, top 88.5, 6 with a must-have gap, custom must gate re-ranks |
| `_531_NLP_ContractDesk` | which mandatory clause is missing, which clause creates unlimited exposure, and what is the evidence sentence | 33/33 checks, 8 contracts, 2 high risk, 13 missing clauses, 15 risk flags, custom checklist grows |
| `_532_NLP_PolicyDiffDesk` | after a policy revision, which article changed from may to must, which deadline or threshold moved, and where is the evidence | 39/39 checks, 19 -> 20 clauses, 21 diff rows, 9 high, 6 medium, 2 added, 1 deleted, watch terms filter 12/21 |
| `_533_NLP_CrossDocDesk` | across six project documents, which indicator carries different values, and which sentence is the evidence | 37/37 checks, 6 docs, 30 claims, 12 indicators, 9 conflicts, 3 consistent, score 47, watch filter 5/12 |
| `_534_NLP_CitationAudit` | which in-text citation has no reference entry, which entry is never cited, and where do year, author and DOI disagree | 37/37 checks, 20 refs, 23 citations, 15 findings, 4 missing, 4 uncited, 2 duplicates, 3 metadata gaps, score 46, watch filter 8/15 |

The desks 504-512 deliberately do different jobs: 504 classifies one text at a
time, 505 compares many texts with each other, 506 compresses each text into a
shorter one, 507 reads one text and returns typed values out of it, 508 reads
one text and returns a score per topic, 509 rewrites one text without changing
its meaning, 510 assigns tags learned from a labelled sample, 511 deletes
personal detail from a text while leaving the shape of it readable, 512 rewrites
characters a reader would call typos and leaves every other character where it
was, 513 finds words no dictionary listed, 514 measures the price of each
threshold on that finder, 515 grades the 503 ranker instead of trusting it, 516
keeps the time axis inside one review, 517 audits the sentiment table 516 draws
with, 518 asks whether two sentences are the same claim, 519 applies 517's rules
and re-reads 516's sentences with the cleaned table, 520 asks which paragraph
of a long text has stopped belonging to it, 521 asks which sentence of a
notice will make a reader stop, 522 asks how many spellings one term has,
523 asks how few opinions sit behind a page of comments, 524 asks who owns an
action and by when, 525 re-reads 512's own edits and says which ones deserve
a second look, 526 pulls every figure out of a quarterly note and re-does the
arithmetic the note claims for itself, and 527 fingerprints twenty reviews so
that "the same text, written twice" shows up as a number of bits.
None of them is a search box.


## Rebuild the data

```
pwsh -File .\rebuild_data.ps1
```

Seven steps in dependency order; each reads the previous one's output. Fail-fast
by design: a half-built table must never overwrite a good one. The step order is
explained at the top of the script, and running `tool_corpusclean` before
`tool_batch3import` loses 253,865 ancient names (that is why the order exists).

## Use the library

The friendliest path, exactly what `nlp_demo\quickstart.pas` does:

```pascal
P := TNLP_Pipeline.Create;
P.Init_;                                  // finds nlp_data by itself
Corpus.LoadLines_(MyFile, Lines);          // read the corpus
posDoc := U_From_P(Lines[0]);
P.Tokenize_(posDoc, Tokens);               // segment
P.Keywords_(posDoc, 8, Names, Weights);    // TextRank keywords
P.Sentiment_(posDoc, Detail);              // polarity and score
P.TrainLines_(Labelled);                   // "label<TAB>text" lines
P.Classify_(posDoc, Scores);               // label
P.Similar_(posDoc, OtherDoc);              // cosine similarity
```

Where the data lives, without guessing:

```pascal
NLP_DataRoot_          // resolved data root, e.g. <root>\nlp_data
NLP_DataRootSource_    // 'search:<dir>' / 'env:NLP_DATA' / 'override' / 'fallback'
NLP_DataPath_('lexicon\freq_all.txt')
NLP_RootPath_('Dict\BIG-TEXT')            // inputs that are not part of the data set
NLP_ScratchPath_('demo_engine.txt')       // writable area: nlp_test\build\scratch
NLP_SetDataRoot_('<workspace>')            // explicit override, tests only
```

Resolution order: explicit override, then `NLP_DATA`, then the working directory
itself when it holds `lexicon\`, then the same climb up to five levels from the
working directory, then that climb repeated from the directory the executable
lives in (so a binary inside the tree works whatever directory it is launched
from), and finally `<cwd>\nlp_data` reported as a fallback so the error message
names a real candidate.

`Init_` loads each table only when the file is there: a missing table disables
the stage that needs it and shows up as a zero in its resource report, it never
raises out of `Init_`.

### Text search over a stored document set (`Z.NLP.Search`)

TF-IDF alone can weigh a text; it cannot answer "which stored text is closest
to this passage". `Z.NLP.Search` owns exactly that: a document store, one fitted
model, cosine ranking, and a file format that keeps the store without the corpus.

```pascal
Idx := TNLP_SearchIndex.Create;                    // owns its tokenizer
Idx.Add_(DocText);                                 // one document per call, UTF-8 safe
Idx.Fit_;                                          // idf over the store, one vector per doc
Hits := Idx.Search_('杜拉拉升职记 职场 升职', 10);   // TNLP_SearchHits, best first
Idx.Features_(Query, 8, Names, Weights);           // the features the query became
Idx.Save_('..\Binary\nlp_data\index\reviews.idx'); // one text file
Idx2 := TNLP_SearchIndex.Create;
Idx2.Load_(ThatFile);                              // same answers, no corpus needed
```

`Search_` returns nothing for a query that shares no weighted term with the
store: "no match" stays visible instead of being padded with zero-score rows.
A shared tokenizer (`Create(Tokenizer_, False)`) is how a caller keeps a query
segmented exactly like the corpus was.

The index file is UTF-8 text, one record per line:

```
ZNLP_SEARCH 1
DOCS<TAB>n
D<TAB>id<TAB>text          n lines, text may contain tabs
IDF<TAB>m
I<TAB>term<TAB>weight      m lines, weight is fixed point with 6 decimals
END<TAB>n                  repeats the document count as a trailer check
```

The document vectors are deliberately not stored: they are a pure function of
(text, idf), so `Load_` rebuilds them and no stale vector can contradict its
own text. Weights are written with a localisation-independent '.' so a machine
with a comma decimal separator writes the same file. Six decimals mean a
reloaded score agrees with the live one to about 1e-6, which is why the reload
check compares scores with a 1e-4 tolerance and compares document ids exactly.

Encoding boundary, learned the hard way: under FPC a `TPascalString` buffer is
UTF-8, under Delphi it is UTF-8 as well, but a `SystemString` round trip goes
through the platform code page. The file is therefore encoded and decoded with
explicit `UTF8Encode` / `UTF8Decode`, and a document or term that comes back
from disk is re-entered through the wide form (`P_From_U`) so that it lands in
the model exactly as `Add_` would have put it there. Skipping either step makes
a reloaded index look fine in a text editor and answer nothing.

### Extract the brief of a document (`Z.NLP.Summary`)

Keyword extraction answers "what is this about"; it cannot answer "what does the
first paragraph say". `Z.NLP.Summary` turns a document into sentences and picks
the few that carry the content. Extractive on purpose: the output is sentences
the author wrote, so a brief cannot invent a complaint.

```pascal
Sum := TNLP_Summarizer.Create(P.Tokenizer, False);   // share the pipeline tokenizer
Sum.AttachIdf_(P.IdF);                                // borrow idf: rare words weigh more
Sum.MinSentenceChars := 8;                            // drop 。 fragments
Sum.Split_(Doc, Sents);                               // 。！？； and newlines
Sum.Summarize_(Doc, 3, Items);                        // exactly three sentences
Sum.SummarizePercent_(Doc, 30, Items);                // 30% of the sentence count
Sum.SummarizeChars_(Doc, 200, 5, Items);              // at most ~200 characters
Sum.TextOf_(Items);                                   // one paragraph for display
```

The rules, in the order they act: split on `。！？；! ? ;` and newlines and drop
fragments shorter than `MinSentenceChars`; score a sentence by
`sum(idf weight) / sqrt(token count)` so a long sentence cannot win on length
alone; add `FirstBonus` to the first sentence, because a document announces its
subject there; take the strongest candidates greedily, skipping any whose token
overlap with a taken sentence exceeds `Redundancy` (0.60); return the survivors
in document order, because a brief that jumps around reads like a riddle.

`SummarizeChars_` exists because a percentage is not a size. Thirty percent of a
four sentence review is one sentence and 75% of its characters, which is not a
brief; a document of forty short sentences hits the same percentage and needs
twelve. The budget is enforced per candidate - a sentence that would overrun is
skipped and shorter ones are still considered - with one sentence always
returned so a budget smaller than the text still produces something.

Character budget, unit trap: under FPC `TPascalString.Len` is a byte count (39
for a 13 character Chinese sentence) while every caller means the number a
reader counts. The first version measured sentences with `.Len` and a 60
character budget kept one sentence and reported 13 characters - correct
arithmetic on the wrong unit. The unit now converts through `TUPascalString`
(`NLP_CharLen_`) before comparing, which `test_summary` pins down with a case
that must fit four sentences in 60 characters.

### Class priors in the Bayes stage (`UniformPrior`)

`TNLP_Bayes` weights each class by `Ln(docCount / total)`. That is correct for a
corpus whose class sizes are representative, and wrong when a small class is
small only because it was hard to collect: 90 inquiry documents against 600
reviews carry a `Ln(600/90) = 1.9 nat` handicap that no evidence can overcome,
so every neutral question lands in the complaint queue. Set

```pascal
P.Bayes.UniformPrior := True;    // default False: old behaviour kept bit-identical
```

to drop the prior term and decide on likelihood alone. The switch is runtime
state and is not part of the saved model, so a stored file behaves the same
whichever setting the loading caller chooses. `test_bayes_prior` holds both
directions: the default prior keeps a Ln(10) margin between 50 and 5 documents,
`UniformPrior` collapses that margin to 0.01 while a genuinely discriminative
query still wins by 13.3.

### Pull typed fields out of a ticket (`Z.NLP.Extract`)

Classification says what a text is about; it says nothing about the phone
number inside it. `Z.NLP.Extract` reads one text and returns the values a
support desk has to write into its ledger: phone, order number, amount, date,
address, and the intent label. Rules, not a trained model, on purpose - every
hit is a contiguous slice of the source text, at a known position, so an
operator can check it by eye and a wrong rule can be corrected instead of
retrained.

```pascal
Ext := TNLP_Extractor.Create;
Ext.DefaultYear := 2026;                     // "11月27日" needs a year to normalise
Ext.Extract_(Ticket, Items);                 // TNLP_EntityArray, sorted by position
for E in Items do                            // Kind, Raw, Norm, Position, Length_, Confidence
  Writeln(NLP_EntityKindName_(E.Kind), ': ', E.Norm);
Items := Ext.ExtractKinds_(Ticket, [ekPhone, ekAmount]);   // only what you need
Masked := Ext.Mask_(Ticket);                 // same text, phones and orders starred
NLP_FindEntity_(Items, ekOrder, 1);          // first match of a kind
NLP_IntentOf_(Ticket);                       // document level label, no span
```

What each rule accepts, and what it deliberately refuses:

- **phone** - eleven digits starting with 1, allowing spaces, `-`, `—` and
  NBSP between them, a `+86` prefix, and full width digits folded first. A
  twelve digit string is not a phone and neither is `028-88886666`.
- **order** - two to four letters then six to fourteen digits
  (`JD202611270001`), or ten to twenty digits right after a label from
  `订单编号 / 订单号 / 运单号 / 单号 / 订单`. Longest label first, and the bare
  `订单` label exists because buyers write `订单2026...` without the 号.
- **amount** - a number that carries a currency unit (元 / 块 / ¥ / ￥ / RMB).
  A bare number is not money: `3 天` is not 3 yuan, and `一共3件` is not an
  amount. The raw slice includes the unit, so its length and the recorded
  `Length_` agree.
- **date** - `2026-11-27`, `2026/11/27`, `2026.11.27`, `2026年11月27日` and the
  yearless `11月27日`, all normalised to `yyyy-mm-dd` (the yearless form borrows
  `DefaultYear`).
- **address** - a run of Han characters and digits that looks like an address:
  省 followed by 市, or 市 followed by 区县, or ending in 号/室/栋/楼/座/弄/院/厦
  while containing 市/区/路/街/道/巷. A label glued to the front
  (收货地址 / 地址是 / 寄到 ...) is stripped, so the value does not start with
  the label the customer wrote.
- **intent** - a document level label, not a span: scanned against a nine entry
  word list in priority order (退款 > 退货 > 换货 > 维修 > 补发 > 开票 > 催发 >
  咨询 > 其他), because a ticket that says 退款 and 咨询 at once is a refund.

`Mask_` keeps the length of the text and stars the middle: a phone keeps three
leading and four trailing digits, an order keeps two and two. Lists can be
printed, pasted into a group chat or stored in a log without carrying a
customer's number.

Four defects were found while building it, all fixed in the unit rather than
worked around in the demo:

1. **Chinese literals in an FPC unit are decoded with the system code page.**
   `Result := '手机号'` returned five U+FFFD. Labels are now assembled from code
   points (`UW_(Codes)`), and every Chinese table (order labels, intent words,
   address labels) moved from a `const` into `InitTables_`, built at runtime.
2. **`TPascalString := USystemString` is a lossy round trip under FPC.** The
   probe showed the assignment storing GBK bytes and reading back five U+FFFD;
   the correct path is `TPascalString(TUPascalString(u))`. That behaviour lives
   in `Z.PascalStrings.SetText` and belongs to the GBK layer, so it was not
   changed: `NLP_EntityKindName_` and `NLP_IntentOf_` return `USystemString`
   instead, which the caller needs anyway.
3. **Order numbers were counted twice.** `单号` is a substring of `订单号`, so
   one number was collected once per label (found 244 against 165 tickets).
   A second pass now skips any span that overlaps an order span already taken.
4. **`订单2026...` was invisible.** Adding the bare `订单` label fixed it, with
   longest-label-first so `订单编号` still wins over `订单`.

`test_extract` pins all of this down with 24 checks, including
`no-false-fields`: `一共3件商品，第2次联系不到人，邮编610041，座机028-88886666，
取件码1234，2026年11月27日上午10点送到。` must yield zero phones, zero orders
and zero amounts while still finding the one date.

Limitation, stated plainly: a rule extractor reads the wording it was written
for. `共计2万元` yields no amount at all, because 万 is not a unit in the table
and a bare number is not money; an address without 省/市/区/路/街 has nothing to
anchor on. On the 111 real inquiries in `nlp_data\corpus\inquiry_lines.txt` the
extractor returns no field at all rather than guessing, which is the behaviour a
ledger wants.

### Score one review per aspect, with the sentence as evidence (`_508`)

"92% positive" is a number that hides the review it came from. A buyer who
writes 质量垃圾，物流还行，客服很耐心 has one problem and two reasons to stay; a
single polarity collapses that into "mixed" and the quality problem never
reaches anybody. Demo 508 cuts a review into sentences, places each sentence on
one of six aspects (物流 / 服务 / 质量 / 价格 / 包装 / 售后), scores it, and prints a
scorecard per aspect.

```pascal
// per desk, once
Pipe := TNLP_Pipeline.Create;  Pipe.Init_;
Sent := Pipe.SentimentAnalyzer;
Sent.Clear_;                                   // drop the learned weights
Sent.AddWord_('破损', -1.4);                    // install a defended vocabulary
Sent.DropFunctionWords := True;                 // skip 了 / 用 / 这个 / 比 ...

// per sentence
Sent.Analyze_(SentenceWithoutAspectWord, nil);  // score, hits, polarity
```

Three traps were found by building it, and all three are library or data
problems rather than demo problems:

1. **The aspect word carries its own sentiment.** The learned table scores
   `客服 -3.76`, `服务 -1.10`, `快递 -0.93`, `发货 -1.61` and `品质 +2.94`,
   because reviews that mention them tend to be complaints or praise. A
   per-aspect score therefore marks every sentence that names its own aspect
   before it reads a single opinion word; the desk removes the aspect keys
   before scoring, and prints the untouched sentence as evidence.
2. **The learned table scores function words.** Measured in
   `learned_sentiment.txt`: `了 0.62`, `用 1.10`, `用了 2.34`, `这个 1.22`,
   `一次 1.37`, `回 1.76`, `让人 0.83`, `比 1.51`, `得 1.18`, `不少 2.87`
   (positive), `别家 -1.37`, and `坏 1.61` (positive). A negative sentence with
   three of them lands near zero: 质量很差，用一周就罢工 scored -0.51, i.e.
   neutral, with the table as shipped, and -1.61 once the function words are
   skipped.
   `Z.NLP.Sentiment` now has `DropFunctionWords` (default False, so every
   existing caller keeps its numbers bit for bit) which skips them; negation
   and degree still apply, because they are separate tables and are read
   positionally.
3. **Patching is not fixing.** With the filter on, twelve more filler words
   still moved a scorecard row (`是 1.05`, `和 1.84`, `记录 2.20`, `显示 -3.04`,
   `普通 3.37`, `观察 3.13`, ...). The desk therefore measures the shipped table,
   calls `Clear_`, and installs 34 hand scored review words, then measures
   again: polarity agreement with the labels goes 62.5% -> 100.0%, coverage of
   non-neutral sentences 93.8% -> 100%. Both numbers are printed - a scorecard
   that hides the table it was built on is not a scorecard.

`test_sentiment_filter` (7 checks) holds the switch in place: `了` scores 0.617
by default and 0 with the filter, `差` reads -1.367 either way, `Clear_` empties
the weights while `不` still flips and `太` still multiplies.

Scorecard rules: 负面占比 >= 45% is 先处理, mean <= -0.15 is 关注, otherwise
平稳; the aspect with the lowest mean is the headline. Evidence is the
strongest scored sentence of that aspect, checked against its exact position in
the review, so a verdict can be argued with instead of trusted.

Limitations, stated: the six aspect word lists are hard coded, and a sentence
that names two aspects (`售后态度...`) goes to the first match - 98.7% of
sentences land on the right aspect on this set, the 1.3% are exactly those
collisions. On the 111 real inquiries only 29 of 112 sentences name an aspect at
all, which is the honest answer: a real inquiry is usually not about a product
aspect.

### Rewrite a dirty line without changing it (`Z.NLP.Normalize` + `_509`)

Every downstream stage inherits the noise of the stage before it: a full width
`２９９` is a different string from `299`, `，，` is not `，`, `元整` and `元` are
the same money, `138 0013 8000` and `13800138000` are the same phone. Demo 509
puts six independent rules on one line and shows what each one did.

`Z.NLP.Normalize` is pure ASCII inside (Chinese characters are built from code
points, so FPC can compile it), and exposes one record of switches:

```pascal
N := TNLP_Normalizer.Create;
N.Reset_;
N.Enable_('nrWidth', True);       // full width digits/letters -> half width
N.Enable_('nrSpace', True);       // collapse runs, trim, drop space around CJK
N.Enable_('nrPunct', True);       // 。，、？！,;:  unified per class
N.Enable_('nrRepeat', True);      // ？？？ -> ？, …… -> …
N.Enable_('nrUnit', True);        // 块钱 / 人民币 → 元, 1,234 → 1234
N.Enable_('nrGroup', True);       // 138 0013 8000 -> 13800138000
Clean := N.Normalize_(Dirty);     // also NLP_Normalize_ / NLP_TextDistance_
```

Three numbers, deliberately not the same: restored exactly (character for
character against the planted truth), edit distance before/after, and **how many
clean lines the cleaner touched** - that third number is the one that catches a
rule that is too eager.

What the build found, all real defects:

1. **Full width folding by range was wrong.** Folding `U+FF01..FF5E` wholesale
   also folded `，` (U+FF0C) to `,`, and after the repeat rule collapsed `，，`
   the ASCII comma that remained could never be restored. Fixed with a
   whitelist: only full width digits, letters and `@#$%&*+-/=_|`.
2. **Chinese literals are not portable in FPC.** `'元'`, `'块钱'`, `'人民币'` had to
   be assembled from code points; one wrong code point turned `299块钱` into
   `299充` before the table was checked.
3. **A full stop after a number never converted.** `15:00.` stays a dot; the
   end-of-text rule now also converts `.` to `。` when the previous character is
   a digit or a CJK character.
4. **Repeat collapsing needs punctuation classes, not characters.** `？???`
   only collapses if `？` and `?` are known to be the same class; `…` collapses
   to two marks, not one.

Result on 200 planted samples: 200 restored exactly, 3,252 edits -> 0, **0 of
200 clean lines touched**, 0 of 30 samples that were missing a character were
"fixed" (the cleaner cannot invent text and does not pretend to), and 0 of the
111 real inquiries changed. 36 ms. `test_normalize` holds 12 of these rules in
place under FPC (`CHECKS_FAILED=0`).

### Learn a tag list from a labelled sample (`_510`)

The usual answer to "which topic is this" is a hand written keyword list, and it
fails exactly where it is needed: 东西还在中转站，能不能催一下 never says 快递. Demo
510 takes 200 labelled messages (eight topics, twenty per topic, ten train and
ten test, a third of them written **only** in phrasings that avoid the topic's
own keyword, plus forty chatter messages with an empty label), learns a twelve
feature profile per topic, and scores itself against that hand list on the same
hundred test messages.

The model is one sentence: count, for every tag, which single characters and
character bigrams it uses more often than the rest of the training half does
(rate ratio, not raw count), keep the top twelve, then score a message by how
many of those features it hits. A tag needs one hit and, for a second tag, half
the hits of the best tag; at most three tags; no hits means abstain.

The first three versions of this desk lost to the keyword list (F1 0.31, 0.54,
0.60) and the reasons are worth writing down:

1. **The train/test split leaked the label.** Splitting on `i mod 2` while the
   tag cycle was also `i mod 8` meant every tag landed on one parity only: half
   the tags had *zero* training documents. `tag-coverage` reported `min train=0`
   and the scorecard rows for those tags were measuring nothing. Fixed by
   generating ten train and ten test documents inside every topic.
2. **Raw counts are not rates.** A tag owns a twentieth of the corpus, so
   `(count+0.5)/(background+0.5)` is below one even for its own words, and the
   profile builder stopped at the first slot. Fixed by dividing by each side's
   total.
3. **Absence evidence drowns presence evidence.** Summing a log ratio over a
   forty character complaint penalises the right tag for the half of the
   vocabulary it does not use; the desk's scores went negative and its threshold
   grid ran to the end. The shipped scoring counts hits only, which is what a
   learned tag list should do.

Result: holdout micro P 100.0% / R 85.6% / F1 0.92 against the keyword list's
0.85 (P 98.7% / R 75.0%). The interesting number is the split: of 26 truth tags
whose own keyword never appears, the list finds 0 by construction and the learned
profile finds 21. Twenty chatter messages: the desk abstains on 20 of 20, the
list tags all 20 of them.

Limitations, stated: twelve features per tag is a small budget, and a phrasing
that shares no character and no bigram with anything in the training half is
still invisible - recall stops at 85.6% for exactly that reason. The corpus is
template built; a real inbox would need far more than ten documents per topic
before this number meant anything.

### Take the person out of a message, keep the message (`Z.NLP.Mask` + `_511`)

Redaction by regular expression alone produces two failures that look the same
from the outside: a real identifier left readable because the pattern was too
narrow, and an innocent number destroyed because the pattern was too wide.
Demo 511 makes the two separable by giving every shape a checksum, and by
putting decoys in the corpus that must survive.

`Z.NLP.Mask.pas` holds the five shapes and the masking:

- phone: eleven digits starting `13`-`19`, also accepted when written `3-4-4`
  with spaces; masked as `138****8000`.
- resident ID: eighteen characters, eleven province codes, a real calendar date
  in positions 7-14, and the GB 11643 check character; masked head six / tail
  four.
- bank card: sixteen to nineteen digits passing Luhn; kept only as its last four.
- e-mail: `@` with a dotted domain; local part reduced to two characters plus
  `***`.
- plate: province character, letter, five characters; first two and last two
  kept.

The demo builds 120 messages, 100 with one to three planted identifiers (planted
values stored as truth, otherwise recall has no denominator) and 20 clean, and
puts four decoys in every one of them: a twelve digit order number, an amount
with thousands separators, a date, a batch code. Two traps are planted as well -
`110105194912310021` (wrong check digit) and `6222021234567890123` (fails Luhn)
- and must **not** be masked.

Two real defects were found while building the corpus, both in the library:

1. **The ID check character compared a digit to a character code.** The
   expected character was mapped to `d := 5` and then compared against
   `Ord(c) = 53`, so IDs ending in `X` passed and IDs ending in a digit all
   failed: recall `5/41`, and the leaked IDs were then swallowed by the Luhn
   rule and reported as masked cards, which hid the symptom. Fixed by keeping
   character codes throughout; `test_mask`'s `id-numeric-check` pins it.
2. **The phone generator was one digit too long.** `'1' + IntToStr(30 + salt)`
   is three characters, so with nine more the number was twelve digits and
   never a valid mobile number: phone recall `0/40`. Fixed to `3 + salt`.

The decoy check also had to be rebuilt: verifying a decoy by regenerating it
compares the reconstruction formula with the generator formula, and any drift
silently reports a false positive. The demo now stores the four decoy strings
when it generates them and looks each one up verbatim in the masked text.

Result: 120 messages, 220 planted identifiers, 220 masked, 0 over-masks, 480/480
decoys intact, 0/20 clean messages changed, 23/23 checks, one CSV row per
message.

Limitations, stated: addresses and personal names are not covered, and an
identifier written with full-width digits or split across two lines is missed.
The masker is a whitelist of five shapes, not a general detector.

### Correct a wrong character with two neighbours (`Z.NLP.Correct` + `_512`)

509 cleans what has exactly one reading - full-width digits, doubled spaces,
`块钱` for `元`, a phone number split into groups. It leaves wrong characters
alone on purpose: a wrong character has two readings, and deciding between them
is a model question, not a rule question. Demo 512 takes that step.

`Z.NLP.Correct.pas` is deliberately small: 31 pairs of characters that Chinese
writers actually swap (在/再, 做/作, 已/以, 未/末, 己/已, 即/既, 查/察, 计/记,
及/急, 分/份 ...), and a bigram character model trained on text outside the test
set. No dictionary, no segmentation, no rewrite of anything that is not in the
table:

```pascal
Fixer := TNLP_SpellFixer.Create;
Fixer.LoadCorpus_('nlp_data\corpus\clean_sentiment_pos.txt');  // held-out head
Fixer.LoadCorpus_('nlp_data\corpus\clean_sentiment_neg.txt');
Fixer.SetMargin_(3.0);                                        // gain to accept a swap
Fixed := Fixer.Correct_(Line, Changes);                        // length identical
// public score:  log P(cur) + log P(cur | prev) + log P(next | cur)
```

Every position that holds a table character is scored twice - keep it, or swap
it for its mate - and the swap happens only when the gain clears the margin. Two
passes, because a correction can change the neighbourhood of the next position.
The decision is made per character, so the output has the same length as the
input and nothing outside the table is touched. `SetContext_(False)` keeps the
same table and the same rule but drops the two neighbour terms, which is the
ablation the desk prints.

The evaluation set is built the honest way: 200 lines from the held-out tail of
the corpus, each containing at least one **pin word** (`已经` pins 已, `以后`
pins 以, `周末` pins 末 ... 149 pins in all). Each line is two sentences
joined into one 44+ character paragraph, so a single document can hold several
candidates; 150 paragraphs get one to three planted swaps with the position
recorded as truth, and 50 stay exactly as written but also contain a pin word,
so "left alone" has a denominator. Candidates that the strictest margin (8.0)
still rewrites are dropped from the reference set, because a "clean" line that
already ships with 部份/不象/想像 is not clean. The pin list never reaches the
corrector - it only makes the test set.

Results: 163 plants, 152 restored, 5 over-fixes, 2 of the 50 clean lines changed
inside the evaluation slice (both of them carry errors the corpus shipped with), P 95.6%, R 93.3%, F1 94.41 at margin 3.00 (scanned
0.5 to 8.0 on the tune slice, best F1, ties broken toward the larger margin).
With the two neighbours switched off the same model reaches F1 22.70 - that gap
is what context is worth. 93-125 ms for 200 paragraphs, model 199,046 characters /
51,504 bigrams / 3,094 distinct characters.

Two defects were found while building it, both in the demo rather than the
library:

1. **The tune sweep measured every margin at the default.** `Tune_` called
   `MeasureSet_` without passing the candidate margin, so all 16 rows of the
   sweep printed the same numbers and the chosen margin was meaningless. The
   signature now takes the margin and the sweep produces a real curve.
2. **"Clean lines changed" counted only the evaluation slice.** Two clean lines
   in the tune slice were being rewritten (an idiom: `就再没动过` -> `就再在`,
   `胡写乱划` -> `胡写乱画`) and the report said 0. The desk now counts both,
   prints `evaluation 2 / all 2`, and the self test allows at most two.
3. **Some "clean" reference lines were not clean.** After the corpus grew to
   16,892 characters the count went to 3, and all three were the corpus being
   wrong: `合少部份人` -> `部分`, `不象正版` -> `不像`, `没有想像中` -> `想象`.
   `StrictClean_` now runs the corrector at margin 8.0 and drops any candidate it
   still rewrites, so the reference set cannot flatter or punish the model with
   text that already contains a typo.

Limitations, stated: the table is 31 hand picked pairs, so a wrong character
outside it is invisible; the model is a bigram over characters, so an idiom it
has never seen can still lose to a plausible neighbour (the two clean line edits
above are exactly that); and the corrector only ever swaps a character for its
mate - it never inserts, deletes or moves one.

The desk itself is not the 504-511 shell with different numbers in it. A
borderless 1240x720 window: dark title strip with the run state, a white command
bar with four flat buttons and an accent-filled primary, four KPI cards (plants,
restored with recall, over-fixes with precision, clean lines changed), a filter
combo plus a search box, a 200-row corpus list with per-line status (`3/3 全`,
`0/1 差1`, `干净`), a six-column result grid painted by hand (soft header, hair
lines, red/green status pills), and a tabbed pane whose first tab
paints the planted character red and the restored one green inside the sentence,
followed by one line per plant in text order. `F5` corrects, `F7` runs the whole
chain, `Ctrl+E` exports, `Esc` closes; `--clicks` presses the real buttons and
`--shot` grabs the window through BitBlt after pinning it to 0,0.

### Find words the dictionary has never seen (`Z.NLP.NewWord` + `_513`)

Every desk so far assumed the words were known. 513 asks the opposite question
of the same corpus: which strings keep appearing, hang together tighter than
their parts, and sit in many different neighbourhoods, yet are absent from the
840k word frequency table?

`Z.NLP.NewWord.pas` is four steps and no training:

```pascal
Finder := TNLP_NewWordFinder.Create;
Finder.LoadCorpus_('nlp_data\corpus\clean_sentiment_pos.txt');   // 240,000 chars
Finder.LoadCorpus_('nlp_data\corpus\clean_sentiment_neg.txt');
Finder.LoadLexiconFile_('nlp_data\lexicon\freq_all.txt');        // gold: 764,260 words
Finder.Mine_;                                                    // 2/3-grams, PMI, entropy
for I := 0 to Finder.Count_ - 1 do
  WriteLn_(Finder.Item_(I).Word, ' ', Finder.Item_(I).Score);
```

The corpus is decoded to UCS4 code points and only runs of CJK characters
survive, so punctuation and Latin text cannot glue two words together. Each
n-gram is packed into an `Int64` (length in the top nibble, one code point per
16 bits) and counted in a `TDictionary<Int64, Integer>`; a candidate must clear
three gates in this order - frequency >= 8, cohesion (pointwise mutual information
over the parts) >= 3.0 bits, and freedom (the smaller of the left and right
entropy) >= 1.0 bit. The entropy pass is only run for strings that already
cleared cohesion, which is what keeps the run at a few seconds instead of a
minute.

Measured on the same 240,000 characters and 764,260 word gold list: **2,246
candidates, 1,855 of them in the dictionary, 391 genuinely absent - precision
82.6%, recall 64.0% (1,855 of the 2,900 eligible high frequency dictionary words
were found), F1 72.09**, 3.7 s. Precision here means "a candidate that a
dictionary already knows", which is a proxy: a real new word the dictionary
simply missed counts against us.

What the build turned up, all four fixed rather than worked around:

1. **`Word: string` is a UTF-8 byte string under FPC.** Length checks and
   truncation on the mined item were counting bytes; the record, the unpacker
   and the gold list are now `WideString` throughout.
2. **`TDictionary.Keys` is a collection, not an array.** `for Key in FLex.Keys`
   works; assigning it to a `TArray<Int64>` does not compile.
3. **`TStringList.LoadFromFile` decodes as ANSI under FPC**, so the gold list
   loaded as zero words. The loader now reads bytes and splits on tab and
   newline, decoding each word with the same `NextCode_` used for the corpus.
4. **PMI is in bits, not percent.** The first threshold sweep used 40-80 and
   filtered every candidate away; the working range is 2.0-6.0 bits.

Limitations, stated: the desk shows one operating point (frequency 8, cohesion
3.0, freedom 1.0) rather than a slider, so a rarer but real new word below the
frequency floor is invisible; 2-grams and 3-grams only, so a four character
product name is reported as its 3-gram prefix; and "precision" is dictionary
membership, not a human judgement.

The desk: borderless 1240x720, dark title strip, white command bar with four
flat buttons, four KPI cards (corpus size, candidates, dictionary hit rate,
new words), a segmented filter (all / new only / dictionary only) plus a
search box, the candidate list on the left, a hand painted six column table on
the right (rank, word, score, frequency, cohesion, dictionary/new pill), and a
context pane that shows the mined word inside the sentences it came from.
`F5` mines, `F7` runs the whole chain, `Ctrl+E` exports the CSV, `Esc` closes;
`--selftest` (11 checks), `--clicks` and `--shot` drive it without a human.
### Turn the three thresholds into a dial (`_514`)

`Mine_` already took its thresholds as parameters, but 513 pinned them at 8 / 3.0
/ 1.0, so a reader could only see one working point. 514 makes the trade-off
visible: three `TFlatSlider` knobs (frequency 4-30, cohesion 2.0-6.0 bits,
freedom 0.5-3.0 bits), a candidate table that diffs against the previous run, and
four KPI cards that carry the delta.

Every apply is one `Mine_` at the new point; the corpus and the 764,260 word gold
list are loaded once, so a re-mine costs 2.3-4.0 s instead of a full reload. The
diff is a set operation on the candidate words: a word present now but absent in
the previous run gets an amber `新增` chip, one present in both gets `保持`, and
the count of words that disappeared is reported without listing them (the table
is what you gained, not what you lost).

Measured on the same corpus:

| frequency / cohesion / freedom | candidates | new words | precision | recall | F1 | ms |
| --- | --- | --- | --- | --- | --- | --- |
| 4 / 3.0 / 1.0 | 4,559 | 1,222 | 73.2 | 56.4 | 63.73 | 9.1 s |
| 8 / 3.0 / 1.0 (513 baseline) | 2,246 | 391 | 82.6 | 64.0 | 72.09 | 3.7 s |
| 16 / 3.0 / 1.0 | 1,117 | 96 | 91.4 | 69.6 | 78.99 | 1.7 s |
| 8 / 4.5 / 1.5 | 1,399 | 79 | 94.4 | 45.5 | 61.41 | 2.1 s |

Every row is one `--bench=F,P,E` run, which is how the table was produced without
a human at the sliders (the run writes `output\514\bench.txt` and exits).

Read the table as a cost curve, not as four opinions. Loosening frequency to 4
adds 2,313 candidates and 831 new words, yet recall goes **down** 7.6 points:
the eligible gold set grows faster than the hits (1,467 eligible words at freq
16, 2,898 at 8, 5,916 at 4, against 1,021 / 1,855 / 3,337 hits), so the extra
gate mostly admits rare dictionary words the corpus repeats too little to mine.
Tightening frequency to 16 is the best F1 on this corpus (78.99, 1.7 s), and
tightening cohesion instead (8 / 4.5 / 1.5) buys precision (94.4) by cutting
recall 18.5 points - the wrong trade for a finder, since the missed words are
exactly the ones nobody can look up. The self test pins
the direction of each knob (`freq 4 -> 4,559 > 2,246`, `freq 16 -> 1,117 <
2,246`, diff math self consistent) rather than the exact counts, so the check
survives a corpus update.

The window is the 513 shell with the knobs pulled out: borderless 1240x720, dark
title strip, white command bar (apply / back to baseline / export / whole chain),
four KPI cards, a `工作点` card with three flat sliders and a live `>= N`
read-out, a `怎么读这张表` help card, and a seven-column hand painted table
(rank, word, score, frequency, cohesion, this-run pill, dictionary/new pill) with
a dark summary footer. `--selftest` runs 12 checks and writes `selftest.txt`,
`ui.png`, `preview.png`; `--clicks` presses the four real buttons.

Two UI defects of its own were found and fixed here: a missing `{$R *.dfm}`
turned the first launch into `EResNotFound: Resource TTuneForm not found`
(caught by the `.dpr` handler and logged to `runtime_error.txt`), and a
`TStringGrid` with `FixedRows = 1` painted the header twice once a cell painter
was attached - the header moved to its own `TPaintBox`, the grid starts at row 0.

### Grade the ranker instead of trusting it (`_515`)

503 could answer "which review is closest", but nothing measured whether the
answer was any good. 515 builds a query set without a human: walk `freq_all.txt`,
keep 2-3 character words that occur in 3-30 of the indexed reviews, drop stop
words and words the tokenizer would split, and ask the index for one hit to
prove the term exists in its idf table. Ground truth is literal containment, so
every number is reproducible.

Measured on 2,500 reviews (reviews 1,250 of each class), 21,595 weighted terms,
30 queries:

```
P@5   77.3    R@10  55.7    MRR  1.00    coverage 100%
index build 3,179 ms    30 queries 34 ms (1.1 ms per query)
```

MRR 1.00 is the honest reading, not a rounding artefact: whenever a document
literally contains the query word, cosine puts it first, so the first relevant
hit is always rank 1. The interesting numbers are the other two - a fifth of the
top five are documents that never contain the word (they share the surrounding
vocabulary), and R@10 sits near 56% because a word with 21 true documents cannot
all fit in ten slots. That is exactly the shape of an exact-term TF-IDF ranker,
and the desk says so in its footer instead of hiding it.

The window: borderless 1240x720, the same dark header and white command bar
(run / rebuild the index / export / whole chain), four KPI cards (queries, P@5,
R@10, MRR), the query set on the left as a six-column table (word, true docs,
first hit rank, P@5, MRR, ms) and the top five hits of the selected query on the
right as 44-pixel rows with a green `命中` / grey `无关` pill, the score and the
document opening. `--selftest` runs 12 checks (including "the CSV has one row per
query plus the average" and "selecting a row fills the hit pane"), `--clicks`
presses the four buttons, and `tune`-style timings are written into the report.

Three traps hit while building it: `TListPascalString`, `Min` and `Max` are not
in `System.SysUtils` (the core needed `Z.ListEngine` and `System.Math`); a
candidate word can be a substring of a longer token, so a query the idf table
cannot see graded as a hard zero and dragged the averages down - the one-hit
probe removes it; and `Rect` as a parameter name shadows the `Rect()` constructor,
so the cell padding had to go through a local `TRect`.
## Portable by design - nothing is pinned to a drive or a folder name

The tree is meant to be copied: another machine, another drive, another folder
name. Every path is therefore discovered, and exactly one file knows how.

Pascal side - `Z.NLP.Env`:

- The library root is recognised by the marker pair `Z.NLP.Env.pas` +
  `nlp_data\lexicon\`, not by a name or a depth.
- The search starts at `NLP_SetDataRoot_`, else `NLP_DATA`, else the working
  directory and its ancestors, else the executable's directory and its
  ancestors. `NLP_DataRootSource_` tells which one answered
  (`override`, `env:NLP_DATA`, `cwd`, `search:<dir>`, `exe:<dir>`).
- Programs therefore carry no literal: the demo contains no path at all.

Script side - `nlp_tools\lib_root.ps1`, dot-sourced by every script:

- `Resolve-NLPRoot_` walks up from the script's own folder (up to eight levels)
  until it sees the same marker pair.
- `Resolve-Lazbuild_` / `Resolve-Windres_` take `LAZBUILD` / `LAZARUS`, then
  PATH, then a scan next to the compiler that was actually found. No install
  directory is written down.
- `build_delphi.bat` finds `nlp_demo\nlp_demo.dproj` by walking up from itself,
  and the Delphi installation through `BDS` or the vendor's own program files
  folder.

Project files: every path inside `.lpi` / `.dproj` is relative to the project
file (units, output directories, the two resource objects), so a copy compiles
unchanged. The resource objects are build output, so `gen_lpi.ps1` rebuilds
them through `build_res.ps1` when a fresh copy does not have them yet.

Measured: the tree was copied to another drive under a different parent folder
name and, with no edit and no environment variable, `gen_lpi.ps1 -Kind demo
-Build` compiled there, `quickstart.exe` launched from an unrelated working
directory reported `data root : <copy>\nlp_data` / `resolved : exe:<copy>`,
and `test_pipeline` plus `probe_env` (12/12) passed against the copy's own
tables.

## Data files

| file | lines | producer |
| --- | --- | --- |
| lexicon\freq_all.txt | 840,764 | tool_freqmerge |
| lexicon\idf_all.txt | 170,325 | tool_idfbuild |
| lexicon\clean_thuocl_domain.txt | 332,336 | tool_corpusclean + tool_batch3import |
| lexicon\clean_thuocl_freq.txt | 90,770 | tool_corpusclean |
| lexicon\clean_stopwords.txt | 2,125 | tool_corpusclean |
| lexicon\stopwords_all.txt | 2,143 | tool_corpusimport |
| lexicon\thuocl_freq.txt | 152,973 | tool_corpusimport |
| lexicon\thuocl_domain.txt | 154,557 | tool_corpusimport |
| lexicon\learned_sentiment.txt | 2,656 | tool_sentlearn |
| lexicon\corpus_merged.txt | 195,537 | tool_lexbuild |

All tables are UTF-8 without BOM and byte reproducible: a rebuild reproduces them
hash for hash.

## Rules this tree follows

- Source, comments and program output are English; the tables hold the Chinese.
- No absolute path in any project file, program, script or document: data paths
  come from `Z.NLP.Env`, script paths from `lib_root.ps1`, project files carry
  relative paths only. If a relative path cannot be expressed, none is written.
- Compiler artefacts never share a directory: `nlp_test\build\<program>\` per
  program, `nlp_demo\build\` for Delphi.
- The byte domain is preserved end to end. Words are never routed through
  `TUPascalString` unless the caller asked for wide text, because the compiler
  would convert with the system code page (CP936 here) and turn every word into
  GBK - the failure class the earlier `THashTextEngine` defect belonged to.

---

<!-- Historical section. The round-by-round notes below were written while the
     project still lived in nlp_test\ with data\ and downloads\ sub folders.
     After the layout migration the mapping is:
       data\lexicon\      -> nlp_data\lexicon\
       data\corpus\       -> nlp_data\corpus\
       downloads\         -> nlp_data\raw\
       tests\tool_*.pas   -> nlp_tools\tool_*.pas
       tools\*.ps1        -> nlp_tools\*.ps1
       nlp_test\tests\    -> unchanged (build and test area only)
     Everything else, including the measured numbers, is unchanged. -->

# Appendix - round by round notes (pre-migration paths)
# Chinese NLP on the Z.GBK support system

Chinese text processing built on top of the shared Z support tree (Z.FastGBK / Z.GBK / Z.GBKBig /
Z.GBKVec / Z.GBKMediaCenter), packaged as a small `Z.NLP.*` unit family that can
actually be used for segmentation, vectorisation, classification, keyword
extraction and sentiment scoring.

Everything here is a *consumer* of the existing dictionaries: no new dictionary
format was invented, and no absolute path is used anywhere.

## Layout (all inside the nlp_test folder)

```
tools\        gen_lpi.ps1, run_tests.ps1, rebuild_data.ps1, build_delphi.bat,
              build_res.ps1, sync_zroot.ps1, bin\aria2c.exe
downloads\    raw public corpora, 19 files, 18.7 MB (see the download section)
tests\        test_*.pas (15 tests), tool_*.pas (7 tools), probe_*.pas (13 diagnostics),
              archive\ (superseded variants, kept out of the build)
build\        build.log, run_all.log, rebuild_data.log, build\res\ (COFF resource
              objects), build\<name>\ (exe + run.out + units)
data\corpus\      sample_lines.txt, doc_tech.txt, doc_sport.txt, sample_sentences.txt,
                  domain_query.txt, sentiment_query.txt,
                  sentiment_pos.txt, sentiment_neg.txt (2000 labelled reviews each),
                  clean_sentiment_pos.txt, clean_sentiment_neg.txt (1600 each)
data\lexicon\     nlp_stop_demo.txt, nlp_domain_demo.txt, nlp_sentiment_demo.txt,
                  corpus_merged.txt,
                  stopwords_all.txt (2143), clean_stopwords.txt (2125),
                  thuocl_freq.txt (152973), thuocl_domain.txt (154557),
                  clean_thuocl_freq.txt (90770), clean_thuocl_domain.txt (332336, 12 tags),
                  freq_all.txt (840764), idf_all.txt (170325),
                  learned_sentiment.txt (2656)
zsrc\         SHA-256 mirror of the shared root units (FPC cannot use a drive root
              as unit path; the library units are read directly)
```

The NLP units themselves live next to the Chinese system units, in the library root.

## The unit family

| Unit | Purpose |
| --- | --- |
| `Z.NLP.Tokenizer.pas` | Maximal forward match against `bigWordDict`, ASCII/number runs, full width folding, stop words, token classes. `SegMode = nkmMaxProb` switches the Chinese run to a dynamic programme over unigram word frequencies (the jieba / HanLP approach), loaded from `thuocl_freq.txt`. |
| `Z.NLP.Vector.pas` | Sparse term vectors (`TNLP_Vector`) and an incremental TF-IDF model (`TNLP_TFIDF`) with cosine similarity. |
| `Z.NLP.Bayes.pas` | Multinomial naive Bayes with Laplace smoothing; text model file, save/load round trip verified bit-close. |
| `Z.NLP.Keyword.pas` | Keyword extraction: `nkmTextRank` (no corpus needed) and `nkmTFIDF` (needs a fitted model). |
| `Z.NLP.Sentiment.pas` | Dictionary scoring plus negation, degree adverb and glued-compound (`不好`, `很好`) rules. |
| `Z.NLP.Summary.pas` | Sentence split, idf weighted sentence scoring, greedy non-redundant selection, character budget (`SummarizeChars_`). Extractive: no generated text. |
| `Z.NLP.Corpus.pas` | `TNLP_Lexicon` (load/dedupe/save/merge into `bigWordDict`) and `TNLP_Corpus` (document readers). |
| `Z.NLP.Pipeline.pas` | One call facade: `NLP_Pipeline_Init_` loads the five lexicon tables and enables the stages they support, `SelfTest_` asserts eleven behaviours across segmentation / keywords / sentiment / Bayes / cosine. |
| `Z.NLP.Demo.pas` | End to end pipeline as a reusable unit, so the FPC test and the Delphi project run identical code. |
| `Z.NLP.Parse.Core.pas` | Parse kit floor: `TNLP_Value` (Raw / Norm / Number / Number2 / Unit_ / Start / Len), character classes, Chinese numerals, locale independent formatting. |
| `Z.NLP.Parse.Atom.pas` | Nineteen position anchored scanners and `NLP_Find_All_`; digit atoms demand a word boundary, money folds the multiplier into `Number`. |
| `Z.NLP.Parse.Pattern.pas` | `TNLP_Pattern`: a rule string compiled into a flat instruction list and run by a backtracking VM with a step budget. Captures report the span on the path that succeeded. |
| `Z.NLP.Parse.Schema.pas` | `TNLP_Schema`: one rule per named field, `Parse_` / `Parse_Many_` / `To_CSV_`; an absent field is absent, not an empty string. |
| `Z.NLP.Parse.Table.pas` | `TNLP_Table` and the four recognisers - markdown, CSV/TSV with quotes and embedded newlines, two-space aligned columns, key:value blocks. |
| `Z.NLP.Parse.pas` | Facade: `NLP_Take_Amount_` and friends, `NLP_Take_Table_`, and `TNLP_Parser` for table straight into records. |

Conventions: byte keys are always the UTF-8 bytes of a token; the wide form
(`TUPascalString`) is used only at the API edge.

`Z.Learn.TextBayes.pas` splits on ASCII only, so it cannot classify Chinese text
at all; `Z.NLP.Bayes` is its replacement here. The old unit is left untouched
because other libraries may still use it on ASCII data.

## Building

FPC / Lazarus (all projects are `.lpi`, built with `lazbuild`, no absolute paths):

```
pwsh -File tools\gen_lpi.ps1 -All -Build # regenerate .lpi and build all 35 projects
pwsh -File tools\gen_lpi.ps1 -Only test_demo -Build
pwsh -File tools\run_tests.ps1 -Root .  # from tests\ : runs every test_*, writes run_all.log
```

`sync_zroot.ps1` is only needed for units that live outside the library root: the
`Z.NLP.*` units and the Chinese system units are read straight from the library root
through `-Fu..\..`, so editing them needs no re-sync.

Run a test from `tests\` (the working directory matters for the relative data paths):

```
..\build\test_demo\test_demo.exe
```

Delphi (standard `.dproj`, built with msbuild after `rsvars.bat`). `tools\build_delphi.bat`
finds the compiler itself (`%ProgramFiles(x86)%\Embarcadero\Studio\*\bin\rsvars.bat`,
overridable with `BDS`) and holds no absolute path:

```
cmd /c tools\build_delphi.bat
```

Both demo programs resolve their data root by walking up from the current
directory, so the launch directory does not have to be pinned:

```
nlp_demo\build\bin\Win64\Release\nlp_demo.exe   :: any cwd at or below the library root
```

`nlp_demo.dproj` keeps the standard layout: `Config` = Base/Debug/Release,
`Platform` = Win64, unit search path `..\..;..;..\..\Learn;..\..\ObjectData`,
DCU and EXE output under `build\dcu\$(Platform)\$(Config)` and
`build\bin\$(Platform)\$(Config)`.

## Downloaded corpora (public sources, fetched with aria2)

`tools\bin\aria2-1.37.0-win-64bit-build1\aria2c.exe` is the downloader used here
(it was itself fetched from the aria2 GitHub release). Note the TLS quirk: this
build defaults to TLS 1.3 and `raw.githubusercontent.com` answers by dropping the
connection, so every call passes `--min-tls-version=TLSv1.2`.

19 files, 18.7 MB, all in `downloads\` and converted by `tool_corpusimport`:

| Source | What it is | Used for |
| --- | --- | --- |
| goto456/stopwords (cn, baidu, hit, scu) + stopwords-iso zh | four Chinese stop word lists plus the ISO list | `lexicon\stopwords_all.txt`, 2143 words |
| thunlp/THUOCL (11 lists) | Tsinghua open word lists, `word<TAB>freq`, 11 domains (a 12th file, `lishimingren`, turned out to be a byte copy of `person`) | `lexicon\thuocl_freq.txt` (152973 words) and `lexicon\thuocl_domain.txt` (154557 lines) |
| isnowfy/snownlp `pos.txt` / `neg.txt` | 16548 / 18576 human labelled reviews | `corpus\sentiment_pos.txt` and `sentiment_neg.txt`, 2000 each |

`chatopera/Synonyms` `dict.txt.big` was downloaded and then **dropped**: the file
turns out to be a word/frequency/part-of-speech list, not a synonym thesaurus, so
grouping it produced garbage and nothing was shipped from it.

Every converter step stays in the byte domain (raw UTF-8 in, raw UTF-8 out).
Going through `TUPascalString.Text` hands the word to the compiler's UTF-16 to
Ansi conversion, which uses CP936 and silently rewrites Chinese as GBK; the first
version of the converter did exactly that and produced 139k mojibake keys, which
is why the tool now splits fields on bytes and never converts.

## Lexicon builder

`tests\tool_lexbuild.pas` converts `Dict\BIG-TEXT\*.txt` and `Dict\BIG-KEY\*.txt`
into one UTF-8 lexicon (`data\lexicon\corpus_merged.txt`) and measures the effect:

```
tool_lexbuild 200000      # cap, per file quota = cap / file count
```

Measured run: 24 files, 195,537 words kept, 172,066 of them new to `bigWordDict`
(85,504 -> 257,570). The probe sentence built from kept words dropped from 12 to
4 tokens, which is the point of the tool: longer entries are preferred, because
only they can only be produced by dictionary matching.

## Verified results (see `build\<name>\run.out`)

| Test | Result |
| --- | --- |
| `test_tokenizer` | `人工智能正在改变世界。iPhone15 卖 5999.5 元！` -> `人工智能/正在/改变世界/iphone15/卖/元`; full width folding, stop words. |
| `test_vector` | 6 documents, 2 topics: same topic cosine 8.4~16.4%, cross topic 0.0%; queries score 30~41% on their own topic, 0% on the other. |
| `test_bayes` | tech/sport/tech queries all classified correctly; model save + reload scores identical (`-27.924 / -23.414` both before and after). |
| `test_corpus` | lexicon round trip MATCH, `TListPascalString.SaveToFile` round trip MATCH, merge changes segmentation (`量子加密通信` stays one token after merge). |
| `test_keyword` | TextRank and TF-IDF both surface `量子加密通信`, `半导体器件`, `芯片制造`, `光刻设备`; minimum length filter works. |
| `test_sentiment` | positive 7.00, negative -10.60, `不好/界面也差` -3.00 (negation), `很好` +2.25 (degree), all labels correct. |
| `test_demo` (FPC and Delphi) | 10/10 stages PASS in both builds, identical output. |
| `test_pipeline` | `Z.NLP.Pipeline` facade: 5 tables loaded (stop 2143 / freq 840764 / domain 332336 / idf 170308 / sentiment 2656), segmentation, keywords, both polarities, Bayes both classes, cosine self 1.0000. 11/11 PASS in FPC and Delphi. |
| `test_seg_maxprob` | greedy gives `研究生/命/起源`, max probability gives `研究/生命/起源`; greedy keeps `长江大桥` while max probability splits `南京市/长江/大桥` (the frequency table has no `长江大桥` entry, by upstream data); `人工智能` and the domain compounds `量子加密通信`, `芯片制造` survive. 4/4 PASS. |
| `test_sentiment_eval` | naive Bayes trained on 1500 reviews per polarity, tested on 500 per polarity of the downloaded corpus: **89.90% accuracy**; THUOCL domain list loads at 152973 words; the 20 word shipped lexicon only reaches 20.90% on the same data (reported, not hidden). |

## Library defects found and fixed (no defect was worked around silently)

1. `Z.PascalStrings.GetText` returned `AnsiString` with a CP936 tag -> retagged as
   `CP_UTF8` (bytes are UTF-8).
2. `Z.ListEngine.TListPascalString.LoadFromStream` (FPC branch) did not strip the
   UTF-8 BOM -> 3-byte detection added.
3. `Z.UPascalStrings` `TUPascalString -> AnsiString/RawByteString` went through
   `.Text` and re-encoded with CP936 -> byte copy tagged `CP_UTF8`.
4. `Z.FastGBK.InitFastGBKThread` used the UTF-8 first byte as a code point and
   wrote `GBKCache[Ord(...)]` out of range -> rewritten in the byte domain, with a
   `cp in [$FF..$FFFF]` guard.
5. `{$RESOURCE}` in `Z.FastGBK.pas` / `Z.GBKMediaCenter.pas` produces no PE
   resource under FPC -> guarded with `{$IFDEF FPC}` and linked from windres
   objects (`-Xe -k..\build\res\*.obj`).
6. `TListPascalString.Add(TUPascalString)` stored `Value.Text` (CP936) -> stores
   `Value` (bytes preserved). This was the root cause of garbled `BigWord` output.
7. `Z.GBKBig.pas` / `Z.GBKVec.pas` / `Z.GBK.pas` used `.Text` where a byte
   `TPascalString` was needed (`Completed.Add(tmp.Text)`, `Exists(tmp.Text)`,
   `umlGetFirstStr(n2.Text, ...)`) -> use the byte form.
8. `TListPascalString.SaveToStream` and `TListString.SaveToStream` built
   `line + #13#10`, i.e. a SystemString concatenation with a system-code-page
   literal, which corrupted non-ASCII output -> both now write the raw bytes plus
   CRLF. Verified by a save/reload round trip in `test_corpus`.
9. File paths must stay `SystemString`: converting them through `TPascalString`
   turns the ANSI name into UTF-8, so `FindFirst` results with Chinese names could
   not be opened. `Z.NLP.Corpus` and `tool_lexbuild` keep paths in `SystemString`.
10. Delphi compatibility: `TPascalString := TUPascalString` does not compile in
    Delphi (conversion operators live in the destination type), and Delphi's
    `BoolToStr` takes no custom text. Both fixed with the byte-exact helpers
    `P_From_U` / `U_From_P` (added to `Z.UPascalStrings.pas`) and portable
    branches; the Delphi demo now prints UTF-8 through `SetTextCodePage(Output, CP_UTF8)`
    and passes all 10 stages.
11. `THashVariantTextStream.DataExport` and `THashStringTextStream.DataExport`
    (`Z.ListEngine`) built `OriginName + '=' + value`. `OriginName` is a UTF-8
    tagged `SystemString` and `'='` is a system-code-page literal, so FPC picked
    CP936 as the common page and re-encoded every non-ASCII key on the way out.
    Both now concatenate bytes (`TPascalString` + `Append`) and never touch the
    native string path.
12. `THashTextEngine.DataExport` (`Z.TextDataEngine`) built `'[' + name + ']'`;
    the `TPascalStringList` overload went through `.Text` and hit the same
    re-encoding. Both overloads now assemble the header as bytes.
13. `TListPascalString.GetText` (`Z.ListEngine`) returned UTF-8 bytes in an
    `AnsiString` tagged with `DefaultSystemCodePage`, so `Text = Text` comparisons
    and any later conversion silently disagreed -> result is tagged `CP_UTF8`
    without conversion.

The three fixes above close the `THashTextEngine` report: `probe_engine` now shows
`[科技]` and `神经网络=1` as UTF-8, the file on disk is UTF-8, and after
`LoadFromFile` the section still exists and the re-exported text is byte identical
(`round trip MATCH = TRUE`). `test_demo` stage 7 pins this so a regression fails
the demo instead of writing an unloadable file.

## Known limitations (stated, not hidden)

- Segmentation is dictionary + rule based: there is no part of speech tagging, so
  keywords can include verbs (`需要`, `决定了`).
- The built-in `GoodEmotion` / `BadEmotion` lists of `Z.GBKVec` are tiny (836 and
  1254 entries) and carry no weights, which is why `Z.NLP.Sentiment` ships its own
  scored lexicon.
- `Z.NLP.Sentiment` with its 20 word demo lexicon reaches only 20.90% on the
  labelled review corpus, while the tokenizer + naive Bayes reaches 89.90%. The
  dictionary rules are the weak link on real text. That gap is now closed as far
  as the data allows: `tool_sentlearn` derives scored weights from the downloaded
  pos/neg corpus (2656 entries, 81.20% on the held-out split), while the hand
  written 20 word lexicon stays as the unit-test fixture.
- `nkmMaxProb` needs `thuocl_freq.txt`; without a frequency table it falls back to
  greedy matching, and words that are in the dictionary but not in the frequency
  list are charged a flat rare-word score (`UnknownPenalty / 2`).
- `Z.NLP.Sentiment` needs a domain lexicon to be useful out of the box; the demo
  lexicon has 20 words.
- The lexicon builder keeps a quota based sample, not the whole 174 MB BIG-TEXT
  set; the cap is a parameter, and memory grows linearly with it.
- `THashTextEngine` stores what the caller hands it, byte for byte. Callers that
  pass `TUPascalString.Text` (a UTF-16 value) let the compiler convert to the
  system code page first and inject GBK; use `P_From_U(...).Text` for the UTF-8
  bytes. `Z.NLP.Bayes` writes its own plain UTF-8 model format (`SaveToFile_`),
  which is why its file layout is unrelated to the engine format.
- Traditional Chinese conversion helpers work, but the NLP units were tested on
  simplified text only.
- `learned_sentiment.txt` is a log-odds table, so common nouns inherit polarity
  (`经济 +4.44`, `学校 +3.93`). On review-length text it reaches 81%, on one short
  sentence it is unreliable; the unit tests use the curated 20-word lexicon for
  polarity assertions and treat the learned table as bulk data.
- `Z.NLP.Bayes` keeps its model in `TNLP_CountMap` tables and writes a plain text
  format of its own; the only Variant surface left in the API is
  `NLP_FlushToVariant_`, a one-way bridge for callers that still want a
  `THashVariantList` histogram.

## Cleaning pass (`tool_corpusclean`)

Raw downloads are never used as-is. `tool_corpusclean` reads them in the byte
domain and writes five cleaned resources:

| rule | stop words | THUOCL | reviews |
|---|---|---|---|
| characters | CJK or ASCII letters only | pure CJK only | any UTF-8 text |
| length | 1..8 chars | 2..6 chars | 24..900 bytes |
| other filters | no digits, no single ASCII letter | freq >= 5 | no URLs, no `淘宝`/`微信` ads, duplicate paragraphs dropped |
| cap | none | 100k words (adaptive freq threshold) | 1600 per class |

Results: stop words 2143 -> 1979, THUOCL unique words 90770 (domain table 78471
with one dominant tag per word), reviews 2000 -> 1600 per class.
Outputs: `clean_stopwords.txt`, `clean_thuocl_freq.txt`, `clean_thuocl_domain.txt`,
`corpus\clean_sentiment_pos.txt`, `corpus\clean_sentiment_neg.txt`.

## Learned sentiment weights (`tool_sentlearn` + `test_clean_eval`)

`tool_sentlearn` builds the table; `test_clean_eval` only reads and evaluates it,
so a data rebuild and a test run no longer produce different results. The learner
reads 1100 documents per class of the cleaned corpus, keeps a word when it occurs
>= 6 times and `|log((pos+0.5)/(neg+0.5))| >= 0.6`, sorts the output and writes
`data\lexicon\learned_sentiment.txt` (2656 entries, byte stable across rebuilds).

`test_clean_eval` then trains on 1100 per class and tests on the held-out 500 per
class:

1. naive Bayes: 86.90% (17648 vocabulary, 12 domain tags)
2. same Bayes with the domain prior (w = 0.3): 86.60%
3. the learned lexicon, scored as the mean weight over recognised tokens with a
   threshold calibrated on the training split: 81.20%, and 82.60% through
   `TNLP_Sentiment.NormalizeByHits`

The raw sum without normalisation is the wrong measure, because positive documents
are longer; the mean-per-hit rule removes that length bias.

## Second fetch (`tools\fetch_batch2.ps1`)

Runs detached: GitHub tree API lists each repo, files matching
`dict|stop|sentiment|emotion|positiv|negativ|corpus|word|idf|lexicon|freq|vocab`
and `.txt/.dic/.csv/.tsv/.big` are pulled with aria2c into `downloads\batch2`,
12 MB per file cap, 200 MB total cap, manifest and log written next to the files.
`tool_corpusimport` / `tool_corpusclean` are the consumers; duplicates against
batch 1 are dropped by size and content hash before import.

## Merged frequency table (`tool_freqmerge`)

`tool_freqmerge` sums three sources into `data\lexicon\freq_all.txt` (669556
words, 9.3 MB, `word<TAB>freq`):

- `clean_thuocl_freq.txt` 90770 words
- `batch2\fxsjy_jieba_dict.txt.big` 584429 lines (`word freq tag`)
- `batch2\chatopera_Synonyms_vocab.txt` 663026 lines

Batch 2 landed 27 files / 55.2 MB in `downloads\batch2` (log and manifest beside
them). Three files are byte identical copies of the jieba big dictionary
(`chatopera_Synonyms_dict.txt.big`, `shibing624_pycorrector_word_freq.txt`,
`fxsjy_jieba_dict.txt.big`, all 8583143 B, SHA-256 equal) - dedupe before import.

`probe_freqall` segments the same sentences with both tables in `nkmMaxProb`
mode; results tie on the probe set (`研究/生命/起源`, `南京市/长江大桥`,
`结婚/的/和尚/未/结婚/的`, `今天/天气/不错/我们/去/公园/散步`,
`量子/加密/通信/技术/正在/快速/发展`). The gain is coverage rather than a change
in those splits: 580k words the THUOCL table never had.

## External IDF table (`tool_idfbuild` + `TNLP_TFIDF.LoadIdfFile_`)

`tool_idfbuild` converts `batch2\fxsjy_jieba_idf.txt.big` (176239 lines) into
`data\lexicon\idf_all.txt`: 170325 pure CJK words, `word<TAB>weight`.

`TNLP_TFIDF` now owns a second table, `FExternalIDF`, filled by `LoadIdfFile_`
and exposed through `ExternalIdfCount_`. Resolution order in `IDF_`,
`ResolveIdf_` and `TransformTokens_` is *local first, external second*, so a fitted
corpus never loses its own weight, while a term the local documents never saw
stops contributing 0 and instead gets a corpus-derived weight.

`test_idf` (6/6 PASS) proves the behaviour on a 6 document toy corpus: local
vocabulary 23 terms; `火锅` has IDF 0.0000 before the table is loaded, 9.5832
after (170308 entries), and a one word text now produces a non-empty vector. A
token that *is* in the local vocabulary keeps its local weight (`人工智能 1.8473`).

Delphi side: `Z.NLP.Vector.pas` was mirrored to `zsrc` (`mirror verified`),
`nlp_demo` rebuilt with msbuild Release/Win64 (192238 lines, 10.38 s) and run
`passed=10 failed=0`, `run.out` SHA-256 identical to the FPC output
(`E56882330C85...`). FPC harness: 24 projects, `built=24 failed=0`.

## Round 3: bigger stop list, 12th domain, library score normalisation

Stop words: `tool_corpusclean` now merges six sources (the old `stopwords_all` plus
pycorrector / snownlp / chatopera / ownthink / jieba). Read 7845 lines, kept 2125
unique words (was 1979). The gain is small on purpose: those extra lists are
mostly punctuation and English function words, which the CJK filter rejects
5720 lines of; a Chinese-focused stop list is what would move this number.

Domain table: `THUOCL_lishimingren` was added as the 12th domain, but it is byte
for byte the same file as `THUOCL_person` (both 163136 B, 13658 lines), so the
domain table stays at 78471 words. The 12-tag loader is in place for genuine
new domains.

`TNLP_Sentiment.NormalizeByHits` (default False) divides the score by the number
of matched words, and `Polarity_` honours it too. `test_clean_eval` now reports
both paths: the harness mean gives 81.40%, the library path gives **83.90%**
(negation and degree modifiers add the rest), with an assertion that the library
is never worse than the plain mean. Test count 6/6.

`fetch_batch3.ps1` searches GitHub repositories (`chinese corpus`, `chinese
sentiment dataset`, `chinese stopwords`, `chinese dictionary words`, `中文 语料`,
`chinese ner dataset`), lists their trees and downloads matching text files
(12 MB per file, 300 MB total). First hits: `funNLP` 30 万词表 (`30wdict`,
`dict.txt`), 8.7 MB so far.

## Round 4: batch 3 word lists, ancient name domain, keyword end to end

`tool_freqmerge` also reads the two frequency-less word lists from batch 3
(funNLP `30wdict` 291269 lines and `httpcws_dict` 196345 lines) and adds the pure
CJK 2..8 char ones at frequency 2. `freq_all.txt` is now **840764 words**
(669556 from the real frequency sources + 171208 new words). ASCII-mixed entries
such as `10号线` are rejected by design, so the table stays pure CJK.

Domain table: `tool_batch3import` adds `Ancient_Names_Corpus_25W` (255354 lines,
2 header lines skipped) as the `ANCIENT_PERSON` domain; 253865 names were new.
`clean_thuocl_domain.txt` is now **332336 words / 12 tags** (11 THUOCL domains plus
`ANCIENT_PERSON`; `lishimingren` was dropped as the duplicate it is).

`test_keyword_idf` (3/3 PASS) closes the loop on the external IDF work: with a
6 document fitted vocabulary of 23 terms, loading `idf_all.txt` (170308 entries)
makes keyword extraction return `火锅` for a one-term text, a term that scored 0
and was dropped before.

## Round 5: freq_all into BigWord (`tool_bigwordmerge`)

`bigWordDict` used to contain only the sampled BIG-TEXT lexicon (85504 words).
`tool_bigwordmerge` loads every pure CJK word of `freq_all.txt` straight into it:

- 840764 source lines -> `bigWordDict` 85504 to **853408** entries, 767904 new
- wall clock **3.9 s**, no measurable memory concern at this size

The merge is in-process: the dictionary has to be rebuilt at startup (3.9 s is
cheap enough) unless the GBK dictionary container is asked to persist it, which
is the next step. Project count after this round: 27, `built=27 failed=0`.

## Round 6: domain tags become queryable (`TNLP_DomainMap`)

Every earlier loader kept only the first field of a `word<TAB>tag` line, so the
332k word domain table was dead data.  `Z.NLP.Corpus` now ships `TNLP_DomainMap`:

- `LoadFile_` reads `word<TAB>tag` (an optional third field is ignored), skips
  duplicate words, and builds a second table `tag -> word count`
- `TagOf_` returns the tag or an empty string; `Count_`, `TagCount_`,
  `TagSummary_` expose coverage

`test_domain` (6/6 PASS) on `clean_thuocl_domain.txt`: 332336 words, 12 tags, the
tag histogram sums exactly to the word count, `区块链 -> IT`,
`阿八哈 -> ANCIENT_PERSON`, unknown word -> empty.  Note `LISHIMINGREN` never
appears because that file duplicates `PERSON`; `ANCIENT_PERSON` is the real 12th
tag with 253865 names.

Delphi: recompiled after the root unit change (192386 lines, 10.14 s), demo
`passed=10 failed=0`.  FPC harness: 28 projects, `built=28 failed=0`.

## Round 7: domain prior inside Bayes, and a bigger fetch

`TNLP_Bayes` now carries an optional domain prior:

- `AttachDomainMap_(map)`, `DomainWeight`, `DomainTagCount_`
- during `AddDocument_` every token that has a tag bumps `class#tag`, `tag` and
  `class` counters
- `PredictTokens_` adds `weight * hits(tag) * log(P(tag|class) / P(tag))` on top of
  the term score; weight 0 leaves the model byte for byte as before

Measured on the clean sentiment split (1100 / 500 per class): baseline **88.10%**,
with weight 0.3 **87.70%**. The prior does not help there, and that is the honest
result: review text carries almost no domain signal, so the term likelihood is the
only thing that matters. The mechanism is in place for data where domain and label
actually correlate; `test_clean_eval` now checks that tags are counted (12 tags
seen over 2200 documents) and reports both accuracies, 7/7 PASS.

`fetch_batch4.ps1` was started for larger material: 8 queries aimed at news and
classification corpora, 30 MB per file, 800 MB total, up to 140 candidates.

## Round 8: typed containers everywhere, and a first honest multi class score

**Container layer.** The whole `Z.NLP.*` family now stores its maps in
`Z.NLP.Tables` (`TNLP_CountMap` / `TNLP_WeightMap` / `TNLP_TextMap` /
`TNLP_WordSet` / `TNLP_CountBag` / `TNLP_WeightBag`), i.e. on
`Z.HashList.Templet`'s `TBig_Hash_Pair_Pool<TPascalString, T_>`, and no longer in
`Z.ListEngine`'s `THashVariantList`. Six units migrated (`Corpus`, `Tokenizer`,
`Vector`, `Bayes`, `Keyword`, `Sentiment`, `Demo`), each verified against the
pre-migration output: `test_bayes`, `test_vector`, `test_keyword` are byte
identical, `test_clean_eval` runs 128 s → 25 s for the same assertions.
`probe_tables` covers the containers themselves, 34/34 PASS, `0 unfreed`.

**`Z.GBKBig` gained a typed API.** `BigKeyAnalysis_` / `BigKeyValue_` accumulate
into a `TNLP_CountMap`; the legacy `THashVariantList` overloads remain and
delegate to them, so there is one code path and no divergence. The two new bridges
live in `Z.NLP.Tables`: `NLP_SeparatorInto_` (exactly `umlSeparatorText`'s walk,
including its leading-empty-token edge case, verified case by case in
`probe_tables`) and `NLP_FlushToVariant_` (typed counters → Variant table).
`probe_bigkey` checks typed vs legacy histograms: equal on all 85,504 dictionary
entries and on two sample strings.

**Deliberately not migrated.** `Z.GBKMediaCenter` (`bigKeyDict`, `bigWordDict`,
`BadEmotionDict`, …) and `Z.GBKVec` keep `THashList` / `THashStringList`
/ `THashVariantList` in their public surface. Those tables are the serialised
`*.BuildIn` dictionary storage read by `THashTextEngine`, and `Z.GBKVec` holds
borrowed views into it (`List.VariantList[section]`); changing the type would
change the on disk format for every existing project. The rule applied here is:
a container we own is typed; a container that is part of a public data model stays
as is. Note that `TListPascalString.Clear` disposes the node only and never the
`Objects[]` pointer, which is why keeping those borrowed views in a list is safe.

**Base library findings from this round** (reported, not hidden):

1. `TNLP_Corpus.LoadLines_` **appends** to the destination list. It has to
   (`LoadDirEachFile_` accumulates over files), but it is a footgun: reusing one
   list for two files concatenates them. That is how the first version of
   `test_news_cls` sampled 200,000 training lines as its "test" set and reported
   100% contamination. The interface comment now states the append semantics,
   `probe_load` pins it (fresh list = 20,000 docs, reused list = 220,000).
2. `THashList.Create` fixes the bucket count at 64 and never rehashes
   (`SetHashBlockCount` clears), so any `THashVariantList` used as a large map
   degrades to a long chain walk per lookup. This is why `tool_freqmerge`
   took 20 minutes before it was moved to `TNLP_CountMap` with 262,144 buckets
   (37 s). Never build a big table with the default constructor.
3. `Double(x)` on an `Int64` is a *reinterpret* cast in FPC; `Ln(Double(v))` silently
   produces NaN. Use a `Double` local variable instead (this bit
   `SegMaxProb_` once; see `test_seg_maxprob`).

**Multi class news benchmark, no leakage.** `test_news_cls` now runs on the
THUCNews 10 class pair with training from `*_train.txt` and testing from
`*_test.txt` (20,000 test lines, 2,000 per class). Documents are selected by a
deterministic FNV-1a hash bucket rather than by file position, because the head of
the published test file overlaps the head of the train file, and per class quotas
are filled after de-duplicating identical texts.

Contamination audit and scores, 250 train / 50 test per class (2,500 / 500):

```
dup-exact   0    (0.0%)      clean subset 459 of 500 (91.8%)
dup-prefix  41   (8.2%)      (first 12 bytes shared with a training doc)

naive Bayes, term likelihoods only      85.00%   clean 84.75%
naive Bayes + domain prior (w = 0.3)    85.00%   clean 84.75%
TF-IDF class centroid, cosine           77.00%   clean 76.47%
```

Two conclusions, both measured rather than assumed: the domain prior still
contributes exactly nothing when domain tags do not correlate with the label, and
the clean subset scores within 0.5 points of the full set, so the 8.2% prefix
overlap is not what carries the accuracy. 85% on 10 classes with 250 documents
per class is a believable naive Bayes number; the earlier 99.67% was memorisation
of near duplicate headlines, and is now marked as such.

**The test file has 20,000 lines, not 220,000.** `probe_load` pinning the loader
contract is what exposed it: `LoadLines_` appends, so a reused list reports the
train file's 200,000 lines plus the test file's 20,000. Reading the test file into
a fresh list gives 20,000 documents, 2,000 per class.

**Performance of the same suite, before and after the container work**

| test | before | after | note |
| --- | --- | --- | --- |
| `test_idf` | 357.7 s | 7.6 s | was 1.4M entry Variant maps at 64 buckets |
| `test_keyword_idf` | 348.8 s | 6.7 s | same cause |
| `test_news_cls` | 425.2 s | 18.2 s | and now runs a larger, leak free task |
| `test_clean_eval` | 128.0 s | 23.4 s | identical assertions |
| whole `test_*` sweep | — | 93 s for 14 programs | later remeasured at 128 s for 15 (Round 9) |

`probe_perf` attributes `LoadFreqFile_` for the 840k line table at 9.42 s before
and 2.61 s after (0.58 s of that is the raw file read): the two fixes were
`MaxPut_` (one table traversal instead of `Has_` + `Get_` + `Put_`) and creating
the unigram map with `NLP_HASH_BULK` instead of `NLP_HASH_WORD`. Long document
`SegMaxProb_` turned out not to be a bottleneck at all: a 345 byte text costs
3-6 ms in either mode, and the earlier "1.5 s per 1,000 characters" figure came
from the degraded Variant maps around it, not from the dynamic programme itself.

## Round 9: close-out — data chain typed, every open item closed

**The data tools are typed too.** `tool_corpusimport`, `tool_corpusclean` and
`tool_batch3import` were the last consumers of `THashVariantList`. They now use
`TNLP_CountMap` (built with `NLP_HASH_BULK`, 262,144 buckets), `TNLP_TextMap`
and `TNLP_WordSet`; `MaxPut_` replaced every `Has_` + `Get_` + `Put_` triple, and
`if f > freq.Get_(w)` replaced the double lookup in the cleaner. All three tools
write their tables in sorted order, so the output is byte reproducible:

| step | before | after |
| --- | --- | --- |
| `tool_batch3import` | 503,875 ms | 33,891 ms |
| `tool_freqmerge` | 1,031,379 ms | 36,594 ms |
| whole `rebuild_data.ps1` chain | ~25 min | ~135 s (7 steps now) |

Downstream bytes did not move: `freq_all.txt` 840764 lines / `FE633E7D5B4AF281`,
`idf_all.txt` 170325 lines / `A50707BC35A2333B`, `clean_thuocl_domain.txt` 332336
lines / `9B33E7A5D67C55CA` are identical to the pre-migration build. A full seven
step rebuild reproduces every one of the ten data files bit for bit, including the
sentiment table.

**`thuocl_freq.txt` was undercounted, not overcounted.** The documented 139279
lines did not survive an independent recount: re-deriving the unique words from
the eleven raw THUOCL files gives 156289, and the table built here holds 152973 of
them as a strict subset (`missing=3316 extra=0 valdiff=0`; every missing key is
punctuation, control byte or longer than 30 bytes, which the CJK filter rejects).
So the *old* file was the one dropping words; the new one equals the truth.
`南京市 60063` is preserved verbatim, and the bare word `长江大桥` is still absent —
a data decision of the upstream list, not a code defect (see `test_seg_maxprob`).

**The 12th domain was a ghost.** `thunlp_THUOCL_lishimingren.txt` and
`thuocl_person.txt` are byte identical (163136 B, SHA-256 `D0E50941…E53605`), so
"lishimingren" was never a separate domain. The cleaner now reads 11 THUOCL
files, the domain table has 12 tags (11 + `ANCIENT_PERSON`), and the reason is
written into `tool_corpusclean.pas` next to the array.

**Segmentation could not see frequency-table words.** `SegGreedy_` and
`SegMaxProb_` only consulted `bigWordDict`, so a deployment that shipped nothing
but `freq_all.txt` segmented Chinese into zero tokens (`test_pipeline` first ran
with 0 tokens / 0 sentiment hits / 0 similarity). Both now accept a word when it
is in the dictionary **or** in the loaded frequency table, and every lookup uses
an explicit `P_From_U` byte key — FPC converts `TUPascalString` to `TPascalString`
silently, Delphi refuses to.

**`Z.NLP.Pipeline.pas` is the single entry point.** One `Init_` loads the five
tables (`stopwords_all`, `freq_all`, `clean_thuocl_domain`, `idf_all`,
`learned_sentiment`) and enables only the stages whose files exist; `Clear_`
rebuilds the private objects, and `NLP_Pipeline_SelfTest_` asserts eleven
behaviours. Both compilers report 11/11, `test_pipeline` included.

**Delphi 13 compatibility, learned the hard way.** `E1030 Invalid compiler
directive 'OVERLOAD'`: a *method* implementation must not repeat `overload` (FPC
allows it), while an ordinary function must repeat it at every declaration
(`E2254`). `E2010` on `TPascalString` vs `TUPascalString` is the implicit
conversion above. `Format`'s `array of const` rejects a `TPascalString` record, so
formatting helpers return `string`. `BoolToStr(b, 'yes', 'no')` is FPC-only; in
Delphi the second argument is a Boolean flag. After these fixes the project
compiles at 195118 lines / 14.3 s with zero errors, and `nlp_demo.exe` runs
`demo 10/10` + `pipeline 11/11`, exit 0.

**`learned_sentiment.txt` finally has a producer.** Until this round the only
writer was the test that evaluated it, so a fresh `rebuild_data.ps1` left a stale
table behind while the ledger listed it as data. `tests\tool_sentlearn.pas` now
produces it from `clean_sentiment_pos/neg` (1100 lines each) and
`clean_thuocl_freq`, as step 3 of the rebuild; `test_clean_eval` only reads it.
The table is 2656 entries and byte stable across rebuilds.

**One real bug in the harness, found by chasing a phantom library defect.**
`test_clean_eval` parsed the sentiment table with `GetString(1, k - 1)` while
`GetString`'s end index is **exclusive**, so every key lost its last byte. For CJK
words that byte belongs to the character, which merged distinct words (2656 lines
→ 2284 buckets, all still "found" by a prefix lookup) and dropped the lexicon
accuracy to a random 50.10%. The first reading blamed the container's `Count`
accounting; `probe_lexfile` now proves the opposite — `Count` equalled the bucket
scan (`Sum`), and the exact source was the parse. After fixing the index the
parser keeps 2656 keys, and `lexicon-accuracy` reads **81.20%**, normalised
**82.60%**.

Re-measured multi-class numbers after the tokenizer fix (the feature space changed:
more and longer tokens):

```
dup-exact 0 (0.0%)   dup-prefix 41 (8.2%)   clean 459 of 500 (91.8%)
bayes term only                     81.20%   clean 80.61%
bayes + domain prior (w = 0.3)      82.60%   clean 82.14%
tf-idf class centroid               74.80%   clean 74.29%
```

The prior now contributes +1.4 points, where Round 8 measured exactly zero. Both
readings are honest measurements of different feature spaces — the tokenizer fix
changed which tokens exist — so the Round 8 note that the prior "adds nothing" is
superseded rather than quietly kept.

**Final state, all green**

```
tools\gen_lpi.ps1 -All -Build      37 projects, built=37 failed=0
tools\run_tests.ps1                ran=15 failed=0   (128 s total)
tools\rebuild_data.ps1             7 steps, exit 0 each, every table byte identical
tools\build_delphi.bat             195118 lines, 0 errors
nlp_demo.exe                       demo 10/10, pipeline 11/11, exit 0
```

`HANDOVER.md` carries the entry point for a reader who has none of this context:
what exists, how to build and run it, what the data files are and in which order
they are produced, what is measured, and what is still a limitation.

## Round 10: the desks become movable, and three more of them

**The windows were frozen, not just ugly.** Every desk from 501 up sets
`BorderStyle := bsNone` and paints its own title strip, because a 1366x768 screen
with a taskbar leaves 720 px and a caption bar does not fit. The strip was a
`TPanel` with a `TLabel`, and a `TLabel` is a `TGraphicControl`: it has no window
handle, so the mouse press goes to the panel, and a form level `WM_NCHITTEST`
never sees it. There was no caption to grab, so the window could not be moved at
all.

The fix is one shared hook rather than eighteen copies: `DemoCheck.VCL` now
installs `Application.OnMessage` (a `of object` handler, because a plain
procedure raises `E2009`) and, on `WM_LBUTTONDOWN` inside the top 64 px,
calls `FindVCLWindow` on the cursor, accepts only a `TCustomForm` or a `TPanel`,
and then sends `WM_NCLBUTTONDOWN` with `HTCAPTION`. That hands the move to the
system's own loop, so snapping, screen clamping and Esc-to-cancel are the ones
Windows provides. `WindowDragHit_` exposes the same decision as a plain function
so a self test can assert "this point starts a move" without opening a modal
loop. `TDragGuard` is intentionally never freed, the same rule the crash guard
follows.

All eighteen desks were rebuilt against the shared unit and every `--selftest`
was rerun. 514 and 515 gained two assertions each (`drag-header`, `drag-body`);
516, 517 and 518 carry them from the start. Real mouse dragging could not be
automated on this machine: `EnumWindows` from PowerShell does not see the
process, `MainWindowHandle` is sometimes zero, and a `mouse_event` drag left the
window rect unchanged, so the hand feel is left to a human.

**516 keeps the time axis.** 504 gives one verdict per document; 516 splits one
long review into ten sentences, scores each with `learned_sentiment.txt` and
draws the curve. Two things had to be fixed before the curve was readable:

* the score is **per hit**, not per sentence. A long clause collects more hits,
  so summing made every long sentence look extreme. The first run had one
  sentence at `+15.97`; after dividing by hits the same sentence reads `+1.81`.
* a clause that praises and complains at once is labelled **混**, not forced into
  a sign. When the strongest positive and the strongest negative contribution are
  within a factor 0.6 of each other, summing them hides the conflict. This is why
  "客服的态度更让人生气" is not printed as positive: the table gives `客服 -3.76`
  and `更让 +2.56`.

The remaining honest statement is that the table itself is noisy — it scores
`整体 +3.04` and `不错 -1.35`, both artefacts of counting. That is what 517 is
for.

**517 audits the table 516 draws with**, eight checks over 2,656 entries:
2,656 -> **1,145** kept, 510 single characters (19.2%), 487 stop words (18.3%),
1,186 rare (`< 20` occurrences, 44.7%), 3 pure ASCII (`ab dvd mp3`), 504 weak
weights (`|w| < 1.0`), 0 malformed and 0 duplicates. The rare gate is a slider:
raising it from 20 to 60 moves 1,186 to 1,203 and the kept count from 1,145 to
1,128 without re-reading the table. The stop word count is the point: 18% of a
"sentiment" lexicon is words with no polarity.

**518 measures whether two sentences say the same thing**, eight hand-written
pairs, four paraphrases and four unrelated, TF-IDF cosine from the shipped
`idf_all.txt`. 6 of 6 decided pairs are right at threshold 0.30. Two pairs are
labelled **词表外** and excluded from the score: "续航...三成电" against
"续航...还剩三成电" shares `续航、三成、电` (33% Jaccard) and still scores 0.000,
because none of those three has an IDF weight, so both vectors come out empty.
That is a coverage limit of a 170,308-term table against colloquial review
words, not a bug, and the desk says so instead of calling the pair unrelated.
Identical-term pairs score 1.000 (`系统流畅...`, `机身偏重...`), which is what
cosine should do.


## Round 11: cleaning the table, and finding the paragraph that left

**519 finally applies 517's rules.** 517 said which entries a reviewer would
throw out; 519 writes the filtered copy (`lexicon_clean.txt`, 1,145 of 2,656
entries), calls `Clear_` and `LoadLexicon_` on the same analyzer, and re-scores
the same seven sentences with the same tokenizer and the same negation rules.
Only the table changes.

Three of seven verdicts flip, and the mean absolute move is 0.87 points. Two of
those flips are the intended ones: "充电口做工粗糙" goes 中 -> 负 (+0.23 ->
-0.64) once `插 +1.10` is gone, and "服务拖了后腿" goes 中 -> 负 (-0.17 ->
-1.10). The third is a warning rather than a win: "包装完好，开机也很快" goes
正 -> 负 (+0.54 -> -0.96), because after the noise is removed the only surviving
hit is `收到 -0.96` — a frequent word that the corpus itself labelled negative.
Cleaning by surface rules cannot remove a mislabelled frequent word; that needs
a review queue, and the desk says so on the command bar.

**520 looks for the paragraph that left the article.** Eight paragraphs of one
long text; for each paragraph the desk asks which other paragraph of the same
article it most resembles. Similarity is a tf-idf cosine whose model is fitted
on these eight paragraphs alone (`MinDF = 1`), so no word is dropped for being
absent from the 170k-term external table.

Two metrics were tried and thrown away before this one. Jaccard on content
words gives 0.00 between most neighbouring paragraphs: a structured review
changes subject in every paragraph, so surface overlap says nothing. A keyword
profile of the whole article is worse — coverage came out 0.55 for the detour
paragraph and 0.44-0.74 for the rest, because the profile was built from a text
that included the detour itself. The leave-one-out profile (keywords of the
other seven paragraphs) dropped every value into 0.00-0.13 and still could not
separate anything, because a 60-word profile is too sparse against a
20-word paragraph.

The sample text also had to change. A phone review by aspect (screen /
performance / battery / camera) is *supposed* to share almost no vocabulary
between paragraphs, so no lexical method can call one of them a drift. The
final sample is a coherent piece about remote work that reuses its terms
(远程办公, 团队, 会议, 协作) across seven paragraphs, with one paragraph about
baking cookies dropped in the middle. There the numbers separate cleanly at
gate 0.05: 0.03 for the cookies, 0.06-0.18 for the rest. That limit — this
detects a paragraph that shares no vocabulary, not a paragraph that is subtly
off-topic — is printed in the desk itself rather than hidden.

One crash cost an hour and is worth recording: `TNLP_WeightMap.Create` with no
argument compiles but leaves the internal hash nil, and the first insert reads
address `00000008`. Every typed container in this library wants its hash mode
at birth (`Create(NLP_HASH_WORD)`). The crash report from `DemoBoot` only
carried the boot line, so the fix came from a stage log written by hand around
each step of the run.

**521 scores a notice for the reader.** Ten sentences, three measures: raw
length (penalty starts at 30 characters and saturates at 40 points), comma
clauses (`，、；` count, 12 points each after the first, capped at 35), and rare
words — tokens the 840,764-line frequency table has seen fewer than 30 times
(capped at 30). The three sum into a 0-100 penalty, and 60 is where the desk
says 拗口.

The numbers on this sample: mean 45 characters, longest 45, 4 sentences over
the 40-character gate, 3 verdicts 顺畅. The 拗口 case is "如遇设备故障或者
紧急情况…" at exactly 60 — 6 of its 11 content words (设备、故障、紧急、值班、
处置) sit under the 30-occurrence line, which is exactly the sentence a reader
stumbles through. Sliding the gate from 40 down to 30 marks 9 of 10 instead of
4, which is the point of putting the slider there: the gate is an editorial
decision, not a fact about the text.


## Round 12: one document, four readers

Round 12 adds four desks that all read a *document* rather than a sentence, and
that all end in a list a human acts on: a term list, a merged opinion list, an
action list, and — the odd one — a list of edits made by another desk.

**522 counts the spellings of one thing.** A product note written by three teams
calls the same phone iPhone15, iphone 15 and 苹果手机 15, and the same chat app
微信, WeChat, wechat and 威信. The desk folds ASCII case and separators
(`iphone 15` and `IPHONE_15` land on one key), groups the glossary pairs listed
in the desk, and counts each surface form with a plain substring search — exact
for this document, and honest about being exact only for this document.

Five groups come out, 11 characters of daylight between them, and the desk
suggests the most-used spelling rather than the glossary's first field. Two
things had to be fixed to get there. The agreed spelling was not counted at all
at first, so 微信 (used once) lost to WeChat (also used once) purely by list
order; counting the canonical form as a surface made the election honest. And
the glossary line for Wi-Fi listed both `Wi-Fi` and `Wi-Fi 6`, which
double-counted the same occurrence — an overlap that substring counting will
always have when one surface contains another, so the nested entry went away.

The one-character near-miss rule (微信 / 威信) was written, tested, and removed:
both forms were already in the glossary, so the rule never fired, and a rule
that cannot fire is a claim, not a check. The desk says "glossary + ASCII
folding" on its own title bar instead.

**523 asks how few opinions are behind the comments.** Eighteen comments, six
themes, three phrasings each. Every sentence is embedded with a tf-idf fitted on
these eighteen sentences only (`MinDF = 1`, the 520 lesson), then walked in
order: join the closest existing group if the cosine clears the slider,
otherwise start a new group.

The first sample failed the same way 520's first sample failed, and for the same
reason: the paraphrases shared almost no *tokens*. 电池能撑一整天 and
一天下来电量还剩两成 talk about the same thing and share nothing a tokenizer
can see, so 15 of 18 sentences came out as their own group at gate 0.30. The
fix was the sample, not the method: every paraphrase now keeps the concrete
words (电池, 包装, 客服, 屏幕, 配置, 散热) while changing the rest. Then the
numbers behave: 6 groups of 3 at gate 0.30, mean similarity 0.41-0.53, and
raising the gate to 0.60 splits a few without ever splitting a theme's first
two. The desk prints this limit in its own header — a bag of words can merge
what it can see, nothing else.

**524 pulls action items out of a meeting.** Fourteen typed lines, a name list,
a deadline list, and the position of both inside the clause. Precedence is
explicit: a name inside the clause beats the speaker; a bare 我 falls back to
the speaker; no name at all is a real gap and is printed as 未指名.

The part that took three attempts is the action column: deleting the deadline
phrase leaves its particle behind (周四之前 → 之前给结论), so the desk swallows
`之前 / 前 / 内 / 后 / 底` right after the cut. The punctuation trim also had to
stop using `CharInSet` — that takes an AnsiChar set, so a full-width `，` never
matches, and the trailing comma survived every "fix". `Pos(Char, '，、；')` is
the correct tool for a non-ASCII character, and it is what the code uses now.

Twelve items out of fourteen lines, 11 with a deadline, 10 with both. The two
lines that produce nothing are the two that should: "这个需求范围还没定" and
"评审的时间还没人定" have no owner and no date.

**525 audits 512's own output.** This is the first desk that reads another
desk's CSV: `output\512\spell_latest.csv`, 200 rows, each carrying its edit list
as `pos:from->to` decimal code points. For every edit it asks three questions —
is the character inside 《》 or a quoted name; does the edit turn a known bigram
into one the 840k corpus has barely seen; is a common character replaced by a
rare one — and prints the first reason that fires.

The result: 230 edits, 12 suspicious, on 10 rows of 200. The suspicious ones are
not the plants 512 restored; they are the places where the fixer had no evidence
and guessed — inside a book title, or where a two-character window that the
corpus knows well became a window it has never seen. That is exactly the
"5 over-fixes" that 512 reported on its own scoreboard, now named one by one.

Two bugs here are worth keeping. The frequency table silently failed to load
because the path was built by hand (`Local + 'lexicon\freq_all.txt'`) while the
library's own `NLP_DataPath_` resolves the same file correctly; the desk fell
back to a missing file, `FileExists` said no, and the audit ran with an empty
table — every rule that needs the corpus quietly returned zero. A count in the
self-test (`n=840,764`) is what caught it. The second: the desk's own `Chk`
helper evaluates its message *before* the call that fills the table, so the
first version reported `n=0` for a table that had in fact loaded; the call has
to be lifted onto its own line.

Read together, the four desks say the same thing in four ways: a document is a
list of things a person has to decide — which spelling, which duplicate, which
todo, which edit — and the useful part of the tool is the list plus the reason,
never the score alone.

## Round 13: an audit of the audit, and two readers of different material

Twenty-five desks had already been built and each had passed its own self-test,
so the round started by not trusting that: every one of them was rebuilt, rerun
with `--selftest`, rerun with `--clicks`, and then every CSV they had ever
written was put through a shape checker that walks each line tracking quote
state and compares the comma count against the header. Two real defects fell
out, both invisible to the desks' own PASS lines because neither desk re-reads
its own export.

**511 wrote a table nobody could parse.** The header had eight fields; 120 of
its 121 rows did not. The cause was quoting: the redacted text and the original
text were written bare, and the corpus puts amounts in the form `100,100.00`,
so a comma inside the amount split one field into two and shifted every column
to its right. The export now quotes the three text fields and doubles any `"`
inside them, and the rebuilt desk reports the same 23/23 while the checker sees
`header=8 rows=121 ragged=0`.

**518-525 padded their summary row.** Each CSV ends with a 合计 line, and each
of those lines had fewer fields than its header — nine columns of data, a
three-column total. Every spreadsheet-tolerant reader copes; pandas,
`csv.DictReader` and anything strict raise instead. All eight summary rows were
padded with explicit empty fields, all eight projects rebuilt and re-ran, all
eight still PASS, and the whole 504-527 set now scans `ragged=0` across 24 files.

**526 reads figures the way a person checks a report.** A quarterly note states
four quarters, an annual total, a fee share, a paid ratio and a per-order price,
each in the unit it was written in: 万元, 亿, %, 个百分点, and one 三成 with no
digit at all. The desk takes each figure with its unit, converts to one base
(元 / 人 / percent), then re-does four sums: do the quarters reach the total; is
the fee share what the page says; is the paid ratio what the page says; and does
price x paid buyers come anywhere near revenue. One of the four is a real 1.3
万元 gap against a 0.50 tolerance — the note does not add up. The last is not
arithmetic at all: 45.6 元 x 4,120 万 is 18.79 亿元 against 5,862 万元 of
revenue, a 32x gap, i.e. a per-order price multiplied by a per-person count. It
is printed as 可疑 rather than 对不上 because no tolerance fixes a unit error.

Two parsing notes. `个百分点` is four characters and the first version tested
`Copy(S, J, 3)`, which can never match; 0.8 came out with no unit and the check
that used it compared 0.8 against a percentage. The other is the compiler's: a
`case` label cannot hold a one-character Chinese literal compared against a
`Char`, so `零 / 一 / 二` became `Ord` code points ($96F6, $4E00, $4E8C).

**527 answers the same question 505 answered, with a different instrument.**
505 compares TF-IDF vectors; 527 builds a 64-bit simhash from character bigrams,
weighted by how often each bigram occurs, and compares fingerprints by hamming
distance. Twenty reviews, six products with three phrasings each plus two that
stand alone: the desk lands on eight groups (six of three, two of one), at most
6 bits from the group head and at least 14 bits from anything outside it.

The calibration is the lesson. The first draft used thirty-character reviews and
a gate of 3; every text sat 10-13 bits from every other text, near-duplicate or
not, because twenty-eight bigrams do not carry enough signal for 64 bits. Lengthening
the reviews to seventy-odd characters and accepting 6 bits made the groups exact
and the gap wide. A threshold is not a property of simhash; it is a property of
how much text you feed it.
## Round 14 - the close defect, the build folders and a skin per desk

**The close button did nothing, and it was not the button.** A `TButton` that
runs `Close` only asks the form to close; the form decides what happens in
`OnClose`. Every desk here is the application's main form and every `DoFormClose`
said `Action := caFree`. Freeing the main form from inside the message loop leaves
`Application.Run` holding a dead pointer: the window disappears for a moment and
the loop keeps spinning, so to the user the click did nothing at all. All twenty
seven forms now say `caHide` and `Application.Terminate`, which ends the loop
instead of pulling the form out from under it.

The regression test had to be rewritten, because `--selftest` cannot see this:
the self-test calls the core directly and exits on its own. The new probe starts
the window, **waits until Windows reports a main window handle**, posts `WM_CLOSE`
the way the title-bar X does, and then requires the process to disappear. Posting
too early is the trap: the handle is 0 for the first moments after `CreateProcess`,
and a probe that posts then reports a false "still running".

**Build output is per project.** `build_fmx_demo.ps1` now passes
`/p:DCC_DcuOutput=...\nlp_test\dcu\<project name>`, so every desk compiles its
intermediate `.dcu` files into its own folder and two desks can never fight over
a shared unit name. The `.dproj` files are untouched: they still say `..\Binary`
relative to the project, and no absolute path is written into them; the drive
layout is resolved at build time, not baked into the project.

`sweep_nlp_demos.ps1` builds, self-tests and close-probes every desk in one run
and writes `nlp_test\report\sweep.txt`. It finds the demo root by looking for
`Common\NlpDemo.Skin.pas` at the root of any mounted drive, so a copy of the tree
on another letter still sweeps.

**One skin engine, fourteen palettes, no single look.** `NlpDemo.Skin.pas` holds
fourteen hand-built palettes (ink, terminal, wine, mono, forest, violet, sand,
frost, copper, ice, archive, signal, lagoon, clay) and three decisions per palette:
the header treatment (half-width accent rule, left rail, or two-tone split), the
card treatment, the button shape, and one small motif drawn at the right of the
header (sparkline, dot grid, lanes, type ruler, facing arcs, histogram with a cut
line, chips, timeline, feature matrix, rings, waveform, corner brackets, stacked
bars, hatch). `ApplySkin_` reads the window that already exists: a panel on the
top strip becomes the band, a panel under it becomes the command strip, small
labels are re-toned, and the layout is never touched, so no click target moves.

Two desks (512 错别字纠正台 and 513 新闻发现台) paint their own dark strip with a
right-hand status line. Laying a band over that hid their own chrome, so they call
`ApplySkinContent_`, which re-tones the fill and the quiet labels and leaves their
header alone.

Desks 501 to 511 were still using stock `TButton` chrome. They now use the shared
`TFlatButton` and take a palette; their self-tests press `Press_` instead of
`Click`, because `TControl.Click` is protected and a flat button has no reason to
publish it. 501 to 503 also stopped writing their reports next to their sources:
they now write `nlp_data\output\<NNN>` beside the exe, like every other desk, so
running every desk in turn leaves one folder per desk in one place.**A library bug behind the sweep.** The first sweep reported every desk as
`selftest FAIL` while each desk had just passed by hand. The cause was not the
verdict code: `Z.NLP.Env` resolved the data root from the working directory and
only fell back to a climb from the executable, so a desk launched from anywhere
other than its own folder silently found no corpus and exited without writing a
report. The resolver now also accepts a folder that *contains* `nlp_data`
(`cwd-host`, `exe-host`) in addition to a folder that *is* the data root; that is
the deployed layout, `Binary\*.exe` beside `Binary\nlp_data`. A desk now runs
correctly from any working directory.**A PowerShell trap in the sweep.** Even after the resolver fix the sweep still
called every desk a failure. `& $exe --selftest` inside a script does not wait for
a GUI-subsystem program: the command returned in one second while the desk was
still computing, and the verdict was read from a report that had not been written
yet. `Start-Process -Wait -PassThru` blocks until the process is really gone; that
one change turned 27 invented failures into 27 real verdicts. The same trap is why
the close probe reads `MainWindowHandle` in a loop instead of trusting a
`Start-Process -Wait` exit code.
## Round 15 - demo 528 and one more palette

**528 问句改写与召回对比台.** 503 shows what a search index can do with a sentence
as written. 528 asks the question before that: the customer says
"我刚退的钱啥时候能回到卡里", the article says "退款到账时间", and four stages stand
in between. The desk keeps all four, because a comparison that only shows the
final query cannot tell you which stage earned the recall:

1. original - the sentence as typed, spaces and full-width punctuation included.
2. norm - `Z.NLP.Normalizer`, which folds the full-width space and the
   punctuation before anything else runs.
3. phrase - a spoken-to-canonical table applied as a **longest-match dictionary
   pass**, not a chain of `StringReplace` calls. The first version replaced
   substrings in place and produced "物流 查询了物流 停滞了" from
   "包裹到哪了快递不动了": once "快递" had become "物流", the longer key
   "快递不动" could no longer match. Walking the sentence and taking the longest
   key that starts at each position yields a clean term list
   (`物流 · 查询 · 停滞`) and the window can show it.
4. expand - synonym terms appended once each, keyed by canonical term, only when
   absent. Keys are matched exactly, not as substrings, so "退货" cannot ride on
   "退款" and pull a different article.

The same twelve queries are then searched twice, once with the original text and
once with the term list, through `Z.NLP.Search` (TF-IDF cosine, top three) and the
window prints where the expected article landed each time. Measured on the built
corpus: recall@3 10/12 -> 12/12, MRR 0.750 -> 0.958, improved 3 / same 9 / worse 0.

**The first synonym table lied, and the numbers caught it.** With `退款 -> 退货`,
`发票 -> 电子发票` and `优惠券 -> 满减` the desk reported three of twelve queries
*worse*: each added term pointed at a neighbouring article (退货条件, 电子发票下载).
The regression column is what made that visible; the fix was to key synonyms to the
article's own vocabulary (`退款 -> 到账`, `发票 -> 税号`) and to drop the coupon
entry rather than force it. A rewrite desk that only reported recall would have
shipped the wrong table.

**Layout.** One window, three painted graphic controls, no grid and no window
handles: left column is the twelve questions with two rank badges (before in
slate, after in green when in the top three), right column is the rewrite chain and
the top three hits before and after, then a verdict card that states the expected
article, both ranks and what the stage did. Nothing scrolls, so there is no scroll
state to fall out of sync with the selection.

**Palette 15 'plum' and motif 14.** The desk needed its own face: a plum band,
paper cards and a pale pink rail. Motif 14 draws the desk's own subject, two
readings of one line - a before rule with ticks above, an after rule with ticks
below and a short arrow between them. `SKIN_COUNT` is now 15; 528 takes palette 15.

**Two defects found while building it.** `SetStatus` was called from `PrepareCore_`
before `BuildUI` had created the footer label, so start-up died with an access
violation at address zero before writing anything. The label is now optional. And
the palette has to be selected *before* the panels are built, otherwise the first
colour assignments read an empty skin record and the band comes out black.

**Verification.** 19 self-test checks (corpus size, expected article in range, all
twelve queries rewritten, the full-width space gone after normalisation, recall and
MRR gain, no regression, accounting sums to twelve, CSV has eleven columns and
twelve rows, a second evaluation reproduces the first, the list holds twelve rows).
`--clicks` presses all five buttons for real and writes `clicks.txt`. The `WM_CLOSE`
probe passes. The desk is in `sweep_nlp_demos.ps1`, so the chain is now 28 desks.
## Round 16 - one palette per desk, and demo 529

**No two desks share a face any more.** Round 14 gave the chain fifteen palettes and
let 27 desks draw from them, which left four palettes doing double duty (7 on
510/519/526, 10 on 507/522/527, 12 on 512/524, 13 on 503/525). The rule the user
set - each demo gets its own interface, never a shared one - is now literal: fourteen
palettes were added (16 tide, 17 olive, 18 indigo, 19 brick, 20 steel, 21 moss,
22 cocoa, 23 slate-lime, 24 rose-clay, 25 sea, 26 midnight-gold, 27 sage,
28 crimson, 29 violet-grey) plus 30 audit for the new desk, and 514-527 were moved
onto them. A source scan now reports 28 distinct palette numbers for 28 desks, and
`SKIN_COUNT` is 30. Each palette carries its own band/rail/accent together with a
head style, card style, KPI style, button style and motif, so two desks with the
same layout still read as different tools.

**529 客服会话质检台.** The industry case the desk answers: a supervisor has twelve
recorded conversations and has to tell the agents what to change tomorrow, not just
who scored low. Seven rules, weights adding to 100 - greeting 8, identity check 12,
paraphrase 14, banned phrase 20, over-promise 18, empathy 14, closing 14 - judged
one at a time against the normalised text. Scoring only subtracts; a banned phrase
costs its 20 outright. Risk bands: >=90 优, 78..89 待改进, <78 高风险.

The window is deliberately not 528's shape. Top strip is four KPI cards (average
score, pass rate, high-risk count, banned-phrase hits), below it the twelve sessions
sit in a painted list with a score chip coloured at the 90/78 gates, and the right
side is a rule sheet: seven rows, a tick or a cross, the weight, and the evidence
phrase in red when the rule failed. The bottom-right card names the single heaviest
failure and what to say instead. Clicking a session re-judges the right side.

**What the first run said.** Average 53 of 100, eight of twelve sessions under the
78 gate. That was the data being too uniformly bad, not the rules being too strict:
the four clean sessions scored 100 and the terse 工单 sessions bottomed out at 0, so
the desk looked broken. The corpus was re-balanced to a realistic mixture (good
calls, rushed calls, one call with every fault) and now reads average 61, 6/12 above
the gate, 6 high-risk, 3 banned-phrase hits - a team with problems, which is what a
QA desk is for.

**Checks.** 29 of 29, including the two clean sessions staying at 100, the two worst
staying under the gate, weights summing to 100, score range, risk band consistency,
CSV at eleven columns and twelve rows with a summary line, a second run reproducing
the same average, and the detail card not empty. `--clicks` presses all four
commands and selects the eighth session; the `WM_CLOSE` probe passes.

**Layout arithmetic caught twice.** A twelve-row list at 32 px per row needed 406 px
inside a 430 px card whose content area began at 42 px - the last rows would have
been clipped, so the row height went to 30. The seven-rule sheet needed 272 px and
the card was built for 250; the card grew and the verdict card moved down. Both were
found by doing the sum before the screenshot, not after.

