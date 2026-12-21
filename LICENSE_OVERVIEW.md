# Z-NLP 许可协议统一说明

> 适用项目：`Z-NLP`（GitHub：`PassByYou888/Z-NLP`）
> 规范版本：Z 系 GitHub 开源项目《许可协议统一规范》v1.0（2026-12-21）
> 整理基线：`main` 分支提交 `8f3054d`（整理前 HEAD）；本文件只汇总许可事实，不替代根 `LICENSE` 与第三方许可原文，也不构成法律意见。

## 1. 结论速览

- 项目定位：Object Pascal 中文自然语言处理工具箱 + 89 台 Lazarus 演示
- 根许可：**MIT**
- SPDX 标识：`MIT`
- 版权归属：Copyright (c) 2026 老张（PassByYou888）；第三方与语料版权见 notices
- 根许可全文：`LICENSE`（MIT）
- 第三方材料登记：`THIRD_PARTY_NOTICES.md` 逐项说明；无 `LICENSES/` 全文目录
- 许可结构：MIT 主许可 + 随仓第三方/历史来源组件与数据资源（已登记说明，未附全文目录）
- 商业分发关注度：**中**。MIT 主许可，AES/Serpent、MD5 汇编、GBK 码表与语料来源仍有未闭合项；仅有独立说明文件，无许可全文目录。

## 2. 原创部分与许可范围

NLP 源码、演示与文档由作者编写整理，按根目录 MIT 发布；`dep/` 与 `nlp_data/`、`GBK/` 包含第三方来源、历史实现与数据资源。

## 3. 第三方组件与派生来源

- `dep/Z.Delphi.JsonDataObjects.pas`：JsonDataObjects（MIT，Copyright (c) 2015-2016 Andreas Hausladen），文件头保留完整 MIT 全文。
- `dep/Z.Cipher.imp_TBlowfish.inc`：mbed TLS Blowfish 移植（Apache-2.0，ARM Limited）。
- `dep/Z.Cipher.imp_TSerpent.inc`：Serpent 官方参考实现移植（作者 Anderson、Biham、Knudsen），未附明确许可文本，保留原声明。
- `dep/Z.AES.pas`：文件头注明基于 EldoS 与 Alexander Ionov 的原创工作并针对 Pascal 优化，无具体许可文本，按原样登记来源。
- `dep/Z.MD5.pas`、`Z.MD5_32.obj`、`Z.MD5_64.obj`：汇编版本基于 Peter Sawatzki（32 位）与 Maxim Masiutin（64 位）的公开工作；非 Windows 使用纯 Pascal 实现。
- 更多逐项见 `THIRD_PARTY_NOTICES.md`；该文件说明不是逐行代码比对结论。

## 4. 非代码资产、预编译产物与外部依赖

- `src/GBK.RES`、`FastGBK.RES`、`GBK/`：GBK/拼音/简繁转换码表资源，外部出处未能核实。
- `nlp_data/lexicon`、`nlp_data/corpus`、`nlp_data/GBK`：由项目脚本清洗、构建或合成的词表与演示语料；未逐条追查原始出处，母体约 506 MB 原始下载语料未收入仓库。
- 演示截图与示例数据。

## 5. 专利、标准与名称

- NLP 算法与语料可能涉及第三方著作权或数据库权利；MIT 只覆盖作者原创代码，不覆盖来源不明的数据资源。
- 无额外专利声明。

## 6. 分发义务与使用前自评

- 分发源码或二进制前：保留 `LICENSE`、版权声明与源文件头归属；第三方组件目前仅有 README 声明，正式分发前须补齐 `THIRD_PARTY_NOTICES.md` 与 `LICENSES/` 全文。如项目为 GPL 许可，须按 GPLv3 提供对应源码并沿用同一许可。
- 修改第三方文件时：保留原版权头与许可声明，并注明修改内容与日期。
- 商业分发、闭源集成、应用商店或硬件内置前：逐项核对第 3、4、5 节的第三方条款与专利状态；GPL 项目不得把衍生作品改为闭源专有许可。
- 不接受任一残余风险时：先替换相关组件或取得授权，否则不要使用或分发。

## 7. 残余风险与待办

- `dep/Z.AES.pas` 许可文本缺失；Serpent 未附明确许可；MD5 汇编上游许可未在 notices 中写全。
- GBK 码表与 `nlp_data/` 语料原始出处与许可未完全核实，商业再分发前需补证或替换。
- 无 `LICENSES/` 目录，第三方许可全文未随仓。
- 仅在 Windows x64 + FPC 3.2.2 / Lazarus 4.8 实测；Delphi、Linux、macOS 未测。

## 8. 维护规则

- 根 `LICENSE` 是根许可的唯一权威文本；本文件只做汇总，冲突时以根许可与第三方原文为准。
- 新增或升级第三方代码、资源、预编译产物时，同步更新 `THIRD_PARTY_NOTICES.md`、`LICENSES/`、源文件头与本文件。
- 第三方许可不得被根许可覆盖或重写；不得删除上游版权头与许可文本。
- 修改本文件须更新整理日期与基线提交。

## 9. 声明

本文件不构成法律意见，不提供专利 FTO 分析，也不构成权利无瑕疵担保。采用前请按自身使用场景核对全部许可原文；有商业或合规疑问时咨询专业律师。
