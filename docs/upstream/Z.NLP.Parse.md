# Z.NLP.Parse —— 声明式文本解析（中文 / 英文通用）

一套「写规则 → 抽字段」的解析库，和 `Z.Parsing` 的定位一致，但面对的不是代码，
而是人写的句子、单据行、粘贴进来的表格。目的是：**能从自由文本里稳定取出程序能用的
结构化数据，不必为每一件事都去调大模型。**

适用的问题：从一段话里取金额 / 数量 / 日期 / 时长 / 区间 / 电话 / 证件号 / 订单号 /
邮箱 / 网址；把一行工单映射成十个字段；把粘贴的表格变成记录集；按自己的规则写一条
DSL 去抽特殊格式。

---

## 1. 五个单元，一层一层

| 单元 | 职责 | 关键 API |
|---|---|---|
| `Z.NLP.Parse.Core` | 底层类型与语言知识：值类型、字符类、中文数字、无 locale 的数字/日期格式化 | `TNLP_Value`、`NLP_Parse_CN_Number_`、`NLP_Double_To_Text_`、`NLP_CSV_Cell_` |
| `Z.NLP.Parse.Atom` | **位置锚定**扫描器：在 `Pos` 处这里是什么 | `NLP_Scan_Amount_` … `NLP_Atom_Scan_`、`NLP_Find_All_` |
| `Z.NLP.Parse.Pattern` | 声明式 DSL：编译成指令流 + 回溯虚拟机 | `TNLP_Pattern.Create_`、`Find_`、`Find_All_` |
| `Z.NLP.Parse.Schema` | 字段 schema：一条规则一个字段，缺失字段是「缺失」而不是空串 | `TNLP_Schema.Add_`、`Parse_`、`To_CSV_` |
| `Z.NLP.Parse.Table` | 表格识别：markdown 管道表 / CSV、TSV（含引号与换行）/ 空白对齐列 / 键值块 | `NLP_Parse_Table_`、`TNLP_Table` |
| `Z.NLP.Parse` | 门面：一句话问一句话答 | `NLP_Take_Amount_`、`NLP_Take_Table_`、`TNLP_Parser` |

分层的理由：底层能单独测（48 项断言全绿），原子层能单独测（约 90 项），规则层能在
不看 schema 的情况下验证「这条规则到底匹配了哪一段」，最后两层只做组装。任何一层出
问题都能定位到那一层，而不是"整个抽取不准"。

---

## 2. 四种最常见的用法

### 2.1 一句话里取一个值

```pascal
uses Z.NLP.Parse;

var V: TNLP_Value;
if NLP_Take_Amount_('应付金额1,234.50元，已付300元', V) then
  begin
    V.Number   // 1234.5
    V.Unit_    // '元'
    V.Norm     // '1234.5元'
    V.Raw      // '1,234.50元'
    V.Start    // 5  （1 基字符下标，不是字节偏移）
  end;
```

`NLP_Take_All_` 拿同一个文本里的全部，`NLP_Take_Date_ / Time_ / Duration_ / Range_ /
Phone_ / ID_ / Order_ / Email_ / Url_ / Percent_ / Quantity_ / Number_` 同形。

> 取「第一个」是有意的：一段话里有三个金额时，哪个才是"这个"金额是业务判断，
> 库不替你做决定。要么收窄规则，要么拿全部自己挑。

### 2.2 一行 = 一条记录

```pascal
Sch := TNLP_Schema.Create_;
Sch.Add_('order_no', '订单(?<order_no>%order)');
Sch.Add_('amount',   '金额[:：]\s*(?<amount>%amount)');
Sch.Add_('placed',   '下单(?<placed>%date)', False);   // 可选

if Sch.Parse_(Line, Rec) then   // 必填字段全中才为 True
  begin
    Rec.Get_('amount')      // '1234.5元'
    Rec.Number_('amount')   // 1234.5
    Rec.Unit_('amount')     // '元'
    Rec.Has_('placed')      // False —— 文本里没有，不是空字符串
  end;
```

`Parse_Many_(TStringList)` 一次处理一批，`To_CSV_(Rows)` 直接出 CSV（含表头、
必要处加引号）。

**「缺失」和「空」分开**是这套库和"字符串截取"最大的区别：报表里把"未填写"和
"填了空"混在一起，均值就会被静默带偏。

### 2.3 自己写规则

```pascal
P := TNLP_Pattern.Create_('订单(?<no>%order)%any{0,8}金额(?<amt>%amount)');
if P.Ok_ and P.Find_(Line, M) then
  begin
    M.Value_('no');      // 'JD202611270001'
    M.Number_('amt');    // 1234.5
    M.Raw;               // 整段命中
    M.Start_; M.Len_;    // 位置与长度
  end;
```

规则语言（`%` 是原子，`(?<name> ... )` 是命名捕获）：

| 写法 | 含义 |
|---|---|
| 普通文字 | 按字面匹配（中文直接写） |
| `%order` `%amount` `%date` … | 原子：交给 Atom 层那套扫描器 |
| `[abc]` `[a-z]` `[^0-9]` `\d` `\w` `\s` `\h` | 字符类（`\h` = 汉字） |
| `( ... )` | 分组，不捕获 |
| `(?<name> ... )` | 命名捕获，最多 16 个 |
| `a\|b` | 择一 |
| `*` `+` `?` `{n}` `{n,}` `{n,m}` | 贪婪重复（回溯时会正确吐字符） |
| `^` `$` | 锚定文本首尾 |
| `%any` | 任意一个字符 |

注意：`.` **不是**通配符，就是句点本身 —— 中文单据里 `45.5` 远比通配常见，
要通配请写 `%any`。`.` `＜` `＞` 都不是语法。

原子清单：`%int %num %amount %qty %pct %date %time %dur %range %phone %tel %id
%email %url %order %code %han %word %ws %nl %punct %quoted %any`。

### 2.4 表格 → 记录

```pascal
T := TNLP_Table.Create_;
try
  if NLP_Take_Table_(Paste_Text, T) then      // 自动判断是哪种表
    begin
      T.Kind;            // tkMarkdown / tkCSV / tkTSV / tkAligned / tkKeyValue
      T.Row_Count; T.Col_Count;
      T.Header_;         // 首行是表头？（markdown 由分隔行证明）
      T.Cell_(1, T.Col_Index_('金额'));
    end;
finally T.Free; end;
```

接上 schema 就是「表格直出记录集」：

```pascal
P := TNLP_Parser.Create_;
P.Add_('订单号', '订单(?<订单号>%order)');
P.Add_('金额',   '(?<金额>%amount)');
P.Table_To_Records_(T, Rows);   // 列名对字段名，单元格过各自的规则
P.To_CSV_(Rows);
```

`Table_To_Records_` 会把单元格再走一遍该字段的规则，所以列里写 `1,234.50元`，
出来就是 `1234.5` + `元`，而不是一段字符串。

---

## 3. 归一化口径（报告要用的那一面）

| 输入 | `Norm` | `Number` / `Number2` |
|---|---|---|
| `1,234.50元` | `1234.5元` | 1234.5 |
| `3万元` | `30000元` | 30000（倍数折进 Number） |
| `8.5%` | `8.5%` | 8.5 |
| `11月30日` | `--11-30` | — |
| `2026年11月30日 13:20` | `2026-11-30 13:20` | — |
| `下午三点` | `15:00` | 54000（当日秒数） |
| `1.5小时` | `1.5小时` | Number2 = 5400（秒） |
| `-18~-15℃` | `-18..-15℃` | Number = -18，Number2 = -15 |
| `一百二十三` | `123` | 123 |

两条硬规则：

- **日期不猜年。** 文本只写 `11月30日` 时得到 `--11-30`，要年份就设一次
  `NLP_Parse_Default_Year`。猜错年份在报表里是看不见的错，留洞是看得见的。
- **裸数字不算金额。** 必须带货币单位，否则"3天"会变成 3 元。

---

## 4. 故意的取舍

- **不做训练式 NER。** 这是规则引擎：规则命中与否可以解释、可以复现、可以写进测试。
  无法用规则表达的语义判断（这段话在投诉还是在咨询）不归这套库。
- **数字原子要词边界。** `SKU123` 里不会抠出 `123`。
- **捕获只报成功路径的区间。** 回溯过程中被放弃的尝试不会污染 `Start_ / Len_`。
- **左边优先、贪婪最长。** 和正则一致，不会有"有时取最长有时取最短"的漂移。
- **有步数预算。** 灾难性规则返回 False，不会挂死进程（`NLP_VM_Step_Limit`）。

与既有单元的分工：`Z.NLP.Extract` 回答"这张工单里有什么实体"（六类实体、带
`Confidence`、带打码），坐标是文档级；`Z.NLP.Parse` 回答"给我这个位置上的东西，
程序能用的形状"，坐标是字符级、可组合、可声明。两者不重复，可以叠用。

---

## 5. 编码与构建

- 单元统一 `{$DEFINE FPC_DELPHI_MODE}` + `{$I ..\Z.Define.inc}`（其中 FPC 分支含
  `{$CODEPAGE UTF8}`），文件必须是 **UTF-8 带 BOM**，这样中文字面量才能正确编译。
- 编译与测试：测试源在 `nlp_test\tests\test_parse_*.pas`，
  `pwsh -File nlp_tools\run_tests.ps1 -Pattern 'test_parse_*'`。
- 当前状态：6 个测试程序、约 240 项断言全 PASS；`run_tests.ps1` 全量 30 个项目
  全 PASS（新增单元未影响既有 NLP 单元）。

| 测试 | 断言数 | 覆盖 |
|---|---|---|
| `test_parse_core` | 48 | 字符类、中文数字、格式化、日期时间归一 |
| `test_parse_atom` | ~90 | 19 个原子扫描器、`Find_All_`、词边界 |
| `test_parse_pattern` | 49 | DSL 全语法、回溯、捕获取值、错误码、Dump |
| `test_parse_schema` | 27 | 必填/可选/默认、改名捕获、批量、CSV |
| `test_parse_table` | 29 | 四种表形、引号换行、对齐列、伪表格排除、URL 冒号不拆键值 |
| `test_parse_facade` | 20 | `Take_*`、表格直出记录 |

---

## 6. 已知边界

- 多行上下文推断（"上面那行的金额属于这个订单"）不做：那需要业务模型，不是解析。
- 不做繁简转换、不做同义词归一（用 `Z.NLP.Normalize`）。
- 表格识别的表头判定是启发式（表头无数字、数据行有数字），`Header_` 可写，能改。
- 键值块只在「标签 + 分隔符 + 值」成立时才拆：`https://` 里的冒号不算分隔符，`服务单见 https://a/b` 不会被拆成两格。
- 中英混排按 UTF-16 码元处理，超长文本（> 1M 字符）建议先切段再解析。
