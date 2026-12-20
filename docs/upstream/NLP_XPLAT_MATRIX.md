# Z.NLP per-file cross-platform compile report

Generated: 2026-12-01 09:05

Units covered: 27 (`Z.NLP*.pas`).  Every unit is compiled on its own; a target only passes when that unit produces a .ppu/.dcu.

## Per target

| Target | Compiler | Units | OK | FAIL | Cache | First failure |
|---|---|---|---|---|---|---|
| Android arm / Delphi | dccaarm | 27 | 27 | 0 | shared -N0 |  |
| Android arm64 / Delphi | dccaarm64 | 27 | 27 | 0 | shared -N0 |  |
| FreeBSD / FPC 3.2.3 | fpc | 27 | 27 | 0 | shared -FU, retried=9 |  |
| iOS arm64 / Delphi | dcciosarm64 | 27 | 27 | 0 | shared -N0 |  |
| Linux arm64 / FPC 3.2.2 | ppca64 | 27 | 27 | 0 | shared -FU + cache-clear retry |  |
| Linux64 / Delphi | dcclinux64 | 27 | 27 | 0 | shared -N0 |  |
| macOS arm64 / Delphi | dccosxarm64 | 27 | 27 | 0 | shared -N0 |  |
| macOS x64 / Delphi | dccosx64 | 27 | 27 | 0 | shared -N0 |  |
| Win x64 / FPC 3.2.2 | ppcx64 | 27 | 27 | 0 | per-unit -FU |  |
| Win32 / Delphi 37 | dcc32 | 27 | 27 | 0 | per-unit -N0 |  |
| Win64 / Delphi 37 | dcc64 | 27 | 27 | 0 | per-unit -N0 |  |

## Per unit

| Unit | dccaarm | dccaarm64 | fpc | dcciosarm64 | ppca64 | dcclinux64 | dccosxarm64 | dccosx64 | ppcx64 | dcc32 | dcc64 |
|---|---|---|---|---|---|---|---|---|---|---|---|
| Z.NLP.Bayes | OK | OK | OK | OK | OK | OK | OK | OK | OK | OK | OK |
| Z.NLP.Corpus | OK | OK | OK | OK | OK | OK | OK | OK | OK | OK | OK |
| Z.NLP.Correct | OK | OK | OK | OK | OK | OK | OK | OK | OK | OK | OK |
| Z.NLP.DataPack | OK | OK | OK | OK | OK | OK | OK | OK | OK | OK | OK |
| Z.NLP.Demo | OK | OK | OK | OK | OK | OK | OK | OK | OK | OK | OK |
| Z.NLP.DemoUI | OK | OK | OK | OK | OK | OK | OK | OK | OK | OK | OK |
| Z.NLP.Env | OK | OK | OK | OK | OK | OK | OK | OK | OK | OK | OK |
| Z.NLP.Extract | OK | OK | OK | OK | OK | OK | OK | OK | OK | OK | OK |
| Z.NLP.Keyword | OK | OK | OK | OK | OK | OK | OK | OK | OK | OK | OK |
| Z.NLP.Mask | OK | OK | OK | OK | OK | OK | OK | OK | OK | OK | OK |
| Z.NLP.NewWord | OK | OK | OK | OK | OK | OK | OK | OK | OK | OK | OK |
| Z.NLP.Normalize | OK | OK | OK | OK | OK | OK | OK | OK | OK | OK | OK |
| Z.NLP.Parse | OK | OK | OK | OK | OK | OK | OK | OK | OK | OK | OK |
| Z.NLP.Parse.Atom | OK | OK | OK | OK | OK | OK | OK | OK | OK | OK | OK |
| Z.NLP.Parse.Core | OK | OK | OK | OK | OK | OK | OK | OK | OK | OK | OK |
| Z.NLP.Parse.Induce | OK | OK | OK | OK | OK | OK | OK | OK | OK | OK | OK |
| Z.NLP.Parse.Match | OK | OK | OK | OK | OK | OK | OK | OK | OK | OK | OK |
| Z.NLP.Parse.Pattern | OK | OK | OK | OK | OK | OK | OK | OK | OK | OK | OK |
| Z.NLP.Parse.Schema | OK | OK | OK | OK | OK | OK | OK | OK | OK | OK | OK |
| Z.NLP.Parse.Table | OK | OK | OK | OK | OK | OK | OK | OK | OK | OK | OK |
| Z.NLP.Pipeline | OK | OK | OK | OK | OK | OK | OK | OK | OK | OK | OK |
| Z.NLP.Search | OK | OK | OK | OK | OK | OK | OK | OK | OK | OK | OK |
| Z.NLP.Sentiment | OK | OK | OK | OK | OK | OK | OK | OK | OK | OK | OK |
| Z.NLP.Summary | OK | OK | OK | OK | OK | OK | OK | OK | OK | OK | OK |
| Z.NLP.Tables | OK | OK | OK | OK | OK | OK | OK | OK | OK | OK | OK |
| Z.NLP.Tokenizer | OK | OK | OK | OK | OK | OK | OK | OK | OK | OK | OK |
| Z.NLP.Vector | OK | OK | OK | OK | OK | OK | OK | OK | OK | OK | OK |

