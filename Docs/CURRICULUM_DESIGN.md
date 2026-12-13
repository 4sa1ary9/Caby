# Caby 用户引导、多语言知识清单与单向语法继承设计

> v2.0 · 与 PLAN.md 同步。原清单全部保留，细分项与框架新增；第 3 节以最新确认的继承策略为准。

本文档定义 Caby 的**首次启动 Onboarding 引导流程**、**开发者画像默认注入机制**、**10 大语言/泛代码知识清单**，以及**跨语言通用概念同步 + 单向语法继承图（DAG）**的精确规则。

---

## 1. 首次启动引导（Onboarding Flow）

首次启动 Caby 时，弹出轻巧原生的 4 步引导窗口（~640×500pt，支持跳过，且**所有选项均可在后续「偏好设置 → 学习画像与知识清单」中随时修改**）。第 1 步为系统权限（见 `UI_UX_SPEC.md`），其后是下面三步学习画像设置：

```mermaid
flowchart LR
    S1["Step 1: 选择开发者身份与领域"] --> S2["Step 2: 选择主力/常用语言"]
    S2 --> S3["Step 3: 快速勾选已掌握语法表单"]
    S3 --> Done["完成初始化 → 常驻菜单栏"]
```

### Step 1：选择开发者身份 / 领域（Role & Domain Persona）
允许单选主身份 + 可选补充标签（也可自定义输入），直接作为默认值持久化并随每次 API 请求发送给大模型：

| 预设身份 | 典型背景与大模型教学策略 |
| :--- | :--- |
| **大模型算法 / AI 研究** | 熟悉 LoRA、SFT、RLHF、Attention、张量广播等算法概念；教学时直接跳过领域常识，优先用 PyTorch/Python 视角类比陌生工程或底层语法。 |
| **Agent / AI 应用开发** | 熟悉 Prompt、Tool Calling、MCP、RAG、异步流式调用；重点拆解 SDK 写法、并发控制、Schema 类型与部署/Shell 命令。 |
| **后端开发** | 熟悉服务架构、数据库、网络与并发；侧重不同语言间的并发原语、泛型/接口、运维排查命令（端口、进程、文本流处理）。 |
| **前端开发** | 熟悉组件化、事件循环、CSS/TS；遇到后端/系统语言或 Linux/Git 命令时，用 JS/TS 的异步与模块心智做类比。 |
| **系统 / 嵌入式 / 底层开发** | 熟悉内存模型、指针、编译链接；遇到高级脚本语言时聚焦语法糖、动态特性与现代工具链。 |
| **编程初学者 / 学生** | 零前提假设，用最清晰直观的短句与生活类比讲解基础语法与符号含义，不堆砌黑话。 |

### Step 2：选择主力 / 常用编程语言（Primary Languages）
支持多选，作为用户的默认背景语言：
- 常见选项：`Python`、`C / C++`、`Java`、`Go`、`Rust`、`TypeScript`、`JavaScript`、`Shell / Linux`、`Git`（另支持一键添加其他语言，如 `SQL`、`Swift`、`Kotlin` 等）。
- **如何作为默认值传给大模型**：
  每次请求自动附带紧凑的 `<learner_profile>` 块（例如：`身份：大模型算法；主力语言：Python`）。当该用户划中一段 Rust、C++ 或 Linux `awk` 命令时，模型知道“他是写 Python 的算法工程师”，会直接用 Python 对照解释语法差异，极大降低理解门槛。
- **智能预填继承建议**：例如用户勾选了 `C / C++` 或 `TypeScript` 作为主力语言，引导页会自动推荐开启对应的单向继承边（如 `C/C++ → Python`、`TypeScript → JavaScript`），由用户一键确认或取消。

### Step 3：快速初始化知识表单（Initial Checklist Review）
直接把用户主力语言及常用工具的语法清单呈现在引导窗中：
- 顶部提供快捷操作：
  - **「我是该语言初学者（全部未勾选）」** — 默认全部留空，遇到即教；
  - **「已掌握基础语法（勾选入门项）」** — 一键勾选循环、条件、函数等基础条目，只留中高阶语法待教；
  - **「该语言已熟练（全部勾选）」** — 一键勾选全部（若开启单向继承，会实时高亮提示联动影响到的下游语言项！）。
- 用户可逐行勾选，勾选项保存为「已掌握」。引导显示已有的「已读懂」和「已熟悉」记录，保存时保留未被本次勾选取代的记录。

---

## 2. 预置 10 套知识清单（可扩展任意冷门/自定义语言）

每套清单包含约 **14–20 项高频易卡壳语法/命令**，严格区分：
- **绑定通用概念（`agnosticConceptId` 非空）**：跨语言可迁移语法，参与「跨语言同步」或「单向继承」；
- **语言独有特性（`agnosticConceptId == nil`）**：该语言特有语法糖或范式，**绝不会被其他语言误继承跳过**（共享语法须显式映射；见 3 节）。

### 2.1 跨语言通用概念词汇表（`AgnosticConcept`）

| Concept ID | 概念名称 | 所属维度 | 典型覆盖语言 |
| :--- | :--- | :--- | :--- |
| `concept.conditional` | 条件分支（`if / else / switch`） | 通用控制流 | 全部编程语言 |
| `concept.loop` | 循环与迭代（`for / while / break / continue`） | 通用控制流 | 全部编程语言 |
| `concept.ternary` | 三元条件表达式 | 表达式语法 | Python / C++ / Java / JS / TS |
| `concept.function` | 函数定义、参数与返回值 | 通用结构 | 全部编程语言 |
| `concept.recursion` | 递归调用 | 通用结构 | 全部编程语言 |
| `concept.lambda` | 匿名函数 / Lambda / 闭包 | 函数式语法 | Python / C++ / Java / Go / Rust / JS / TS |
| `concept.error_handling` | 异常捕获或显式错误处理机制 | 错误处理 | 全部编程语言 |
| `concept.oop_class` | 类 / 结构体 / 继承与方法绑定 | 类型与对象 | Python / C++ / Java / TS / JS |
| `concept.interface_trait` | 接口 / 抽象基类 / Trait 多态 | 类型抽象 | C++ / Java / Go / Rust / TS |
| `concept.generics` | 泛型 / 模板参数化类型 | 静态类型系统 | C++ / Java / Go / Rust / TS |
| `concept.static_typing` | 静态类型标注与类型推导 | 静态类型系统 | C++ / Java / Go / Rust / TS / Python(注解) |
| `concept.async` | 异步与并发（`async/await` / 回调 / 协程） | 并发异步 | Python / C++ / Java / Go / Rust / JS / TS |
| `concept.collections` | 常见集合操作（数组/列表/字典/哈希表） | 数据结构语法 | 全部编程语言 |
| `concept.module_import` | 模块导入导出与命名空间 | 模块组织 | 全部编程语言 |
| `concept.bitwise` | 位运算与掩码（`&`, `|`, `^`, `<<`, `>>`） | 底层运算 | Python / C++ / Java / Go / Rust / JS / TS |
| `concept.regex` | 正则表达式语法 | 文本匹配 | 全部编程语言 + Shell |
| `concept.memory_pointer` | 指针 / 引用 / 栈堆内存模型 | 底层内存 | C++ / Rust / Go |

### 2.2 十套预置清单概览

1. **Python（20 项）**
   - *通用映射（10 项）*：条件分支、循环、三元表达式 `a if cond else b`、函数与默认参数、匿名函数 `lambda`、异常处理 `try/except/finally`、类与继承、异步 `async/await`、集合字面量（List/Dict/Set/Tuple）、模块 `import / from ... import`。
   - *Python 独有（10 项）*：切片语法 `[start:stop:step]`、列表/字典/集合推导式、可变参数与解包 `*args / **kwargs`、上下文管理器 `with`、装饰器 `@decorator`、生成器与 `yield`、类型注解（`Optional`/`Union`/`|`）、f-string 格式化与表达式、海象运算符 `:=`、魔术方法（`__init__`/`__call__`/`__getitem__`）。

2. **C / C++（20 项）**
   - *通用映射（11 项）*：条件分支与 `switch`、循环（含范围 `for`）、三元表达式 `?:`、函数声明与重载、Lambda `[capture](args)`、类/结构体与继承、虚函数与抽象接口、模板泛型 `template<typename T>`、位运算、指针 `*` 与取地址 `&`、异常 `try/catch`。
   - *C/C++ 独有（9 项）*：引用与常引用 `const T&`、头文件与宏预处理 `#include/#define/#ifdef`、内存管理 `new/delete/malloc`、RAII 与构造/析构生命周期、智能指针 `unique_ptr/shared_ptr`、命名空间 `namespace` 与 `::`、STL 迭代器与算法、右值引用与移动语义 `T&& / std::move`、显式类型转换 `static_cast/reinterpret_cast`。

3. **Java（18 项）**
   - *通用映射（11 项）*：条件分支与 `switch`、循环（含增强 `for`）、三元表达式、类/继承/多态、接口与抽象类、泛型 `<T extends ...>`、Lambda 与函数式接口、集合框架 `List/Map/Set`、异常处理 `try/catch/throws`、包与 `import`、并发异步 `CompletableFuture`。
   - *Java 独有（7 项）*：访问修饰符与 `static/final`、Stream API 链式管道、空安全容器 `Optional`、`try-with-resources` 自动关闭、注解 `@Override/@Bean`、`record` 记录类与 `enum`、`synchronized` 与锁语法。

4. **Go（19 项）**
   - *通用映射（10 项）*：条件分支（含 `if` 初始化短语句）、`for` 统一循环、函数与多返回值、匿名函数与闭包、隐式接口 `interface`、泛型 `[T any]`、显式错误返回 `if err != nil`、切片与 Map 操作、包导入与大小写可见性、指针 `*T / &x`。
   - *Go 独有（9 项）*：结构体与方法接收者 `func (t *T)`（内嵌与 Struct Tag 作其子项）、短变量声明 `:=`、结构体内嵌（组合替代继承）、`defer` 延迟执行、`goroutine`（`go fn()`）、`channel` 通信（`chan` / `<-`）、`select` 多路复用、Struct Tag（如 `` `json:"name"` ``）、`context.Context` 取消与超时传递。

5. **Rust（19 项）**
   - *通用映射（9 项）*：条件表达式、循环（`loop/while/for`）、函数与表达式返回、闭包 `|x| ...`、泛型 `<T>`、Trait 多态与 `impl`、模块 `mod/use/pub`、异步 `async/await`、指针与引用基础。
   - *Rust 独有（10 项）*：结构体、枚举与 `impl` 块、所有权（Ownership）与 Move 语义、借用（`&T` / `&mut T`）与借用检查、生命周期标注 `'a`、模式匹配 `match` 与 `if let`、`Option<T>` 与 `Result<T, E>`、`?` 错误传播运算符、智能指针（`Box`/`Rc`/`Arc`/`RefCell`）、派生宏与声明宏（`#[derive(...)]` / `println!`）、`unsafe` 块基础。

6. **TypeScript（24 项）**
   - *通用映射（10 项）*：条件分支、循环、三元表达式、函数与箭头函数、类与访问控制、接口 `interface`、泛型 `<T>`、静态类型注解与推导、异步 `Promise / async-await`、ES 模块 `import/export`。
   - *TypeScript 专项（8 项，含 JS/TS 共享项）*：联合类型 `A | B` 与交叉类型 `A & B`、类型别名 `type` vs `interface`、可选链 `?.` 与空值合并 `??`（JS/TS 共享语法，非 TS 独有）、类型收窄（Type Narrowing / Type Guards）、工具类型（`Partial`/`Pick`/`Omit`/`Record`）、`keyof` 与索引访问类型、条件类型 `T extends U ? X : Y`、泛型约束与 `as const` / 断言。
   - *与 JavaScript 同形共享（6 项）*：变量声明与作用域、解构与展开、模板字符串、数组高阶方法、严格相等与隐式类型转换、原型链与 `this` 绑定；与 JS 对应项绑定同一共享概念，经 TypeScript → JavaScript 边继承。

7. **JavaScript（16 项）**
   - *通用映射（9 项）*：条件分支、循环、三元表达式、函数与箭头函数 `=>`、闭包与词法作用域、类 `class`、异常处理 `try/catch`、异步 `Promise / async-await`、模块 `import/export`。
   - *JavaScript 专项（7 项，均与 TS 同形共享）*：变量作用域 `let/const/var`、解构赋值与展开运算符 `...`、模板字符串 `` `${x}` ``、可选链 `?.` 与空值合并 `??`、数组高阶方法 `map/filter/reduce`、原型链与 `this` 绑定、严格相等 `===` 与隐式类型转换。

8. **Shell / Linux 命令与语法（20 项）**
   - 管道 `|`、重定向 `>`/`>>`/`2>&1`/`/dev/null`、变量与引号规则 `` `$VAR` ``/`` `"$VAR"` ``、命令替换 `` `$(...)` ``、条件判断 `[ ]`/`[[ ]]` 与短路 `&&`/`||`、进程排查 `ps`/`kill`/`pkill`、端口与网络诊断 `lsof`/`ss`/`netstat`/`nc`、文本搜索 `grep`/`rg`、列处理与流编辑 `awk`/`sed`、参数批处理 `xargs`、权限与归属 `chmod`/`chown`、文件检索 `find`、归档压缩 `tar`/`zip`、HTTP 调试 `curl` 参数、环境变量与 `export`/`PATH`、后台与守护 `&`/`nohup`、磁盘与目录 `df`/`du`、远程连接 `ssh`/`scp`、Shebang 与脚本循环、Glob 通配符与花括号展开。

9. **Git 命令与工作流（15 项）**
   - 三区概念（工作区/暂存区/版本库）、分支切换 `switch/checkout`、`merge` 合并、`rebase` 变基与 `-i` 交互变基、`cherry-pick` 拣选、`stash` 暂存栈、`reset`（`--soft/--mixed/--hard`）、`revert` 安全回滚、`reflog` 历史找回、`fetch` vs `pull`、提交祖先引用 `HEAD~n`/`^`、`diff` 差异对比、`log` 过滤与格式化、远程追踪分支 `upstream`、Tag 与 Submodule 基础。

10. **通用编程（20 项，兜底与自定义语言模板）**
    - 核心 12 项：变量与赋值、基本数据类型、算术运算、比较与逻辑运算、条件分支、循环、函数调用/定义、参数与返回值、作用域、集合与数据结构、类与对象、错误处理。
    - 概念补齐 8 项：三元表达式、类型标注与推导、泛型、字符串与格式化、正则表达式、接口与抽象类型、模块导入、异步与并发；除字符串外均绑定通用概念，自定义语言从模板复制后可参与同步与继承。
    - 当遇到 SQL、Swift、Kotlin、Lua 等未预置的冷门/其他语言时，用户可点击「+ 新建语言清单」（基于通用编程清单及其二级项或空白创建，引导页与知识库一致），且 AI 在教学过程中识别出的清单外语法点可直接以「新发现」卡片形式展示，一键勾选收录。

---

## 3. 单向语法继承图（Directed Acyclic Graph）与双向同步

### 3.1 两种教学策略（用户已确认）

设置页的全局策略决定自动同步和继承项的讲解深度，显式标记按各档位生效。
- 完全跳过：推导为已掌握的项不再单独教学；原文整体解释仍可提及其作用。
- 仅跳过概念（建议默认）：用 1–2 句简要说明目标语言的写法和当前作用。同形共享语法可跳过。用户可为目标语言的知识点单独标记熟悉度。

C++ 的 `cond ? a : b` 可推导到 Python 的 `a if cond else b`。完全跳过策略省略该知识点，简短策略只讲 Python 写法和当前用途。直接掌握项在两种策略下均跳过，用户可主动展开。知识库显示显式熟悉度与自动推导来源。

### 3.2 状态模型与规则配置

- Topic：稳定 `topicId`、trackId、名称、别名、`agnosticConceptId`（可空）、子项、版本、来源、可选 dialect/framework/version。大类展示保持约 14–20 个，内部允许更细粒度；同一大类勾选前展示将影响的子项。
- 每个知识点最多保留一条显式记录。浮窗点击未选档位会直接设为该档，再次点击已选档位会沿「已掌握 → 已熟悉 → 已读懂 → 未学」逐级回退。同步或继承使讲解跳过时，浮窗将「已掌握」显示为选中，回退会保存显式的 `familiar`。
- 从「已读懂」退到「未学」时，先判断删除该记录后是否会重新产生同步或继承。有来源时保存 `overrideUnmastered`，其余情况删除记录。知识库的「恢复自动推导」仍可清除显式记录，上游规则和记录保持原值。浮窗悬停提示分别说明设档效果或回退目标。
- 双向同步开关 `syncAgnosticConcepts`，按概念及明确选定的 track 集合配置，初始关闭（建议）。默认白名单仅条件、循环、函数、递归、基本集合/运算等基础概念；用户可以配置其他概念。双向同步仅从直接掌握记录推导，不将 DAG 继承结果反向传播到同步组。
- 单向 `InheritanceRule`：sourceTrackId、targetTrackId、isEnabled、allowedConceptIds。默认白名单按边设定，用户可编辑；未绑定概念的独有项绝不传播。框架知识默认不参与语言级继承。
- 对某一概念，若某双向同步组同时包含一条启用单向路径的起点与终点，该路径上的相关概念不能双向同步（添加/启用时提示冲突并由用户确认关闭该概念的双向映射，或移除该边概念）。同一概念若存在经同步组与有向边构成的隐式回路，也拒绝配置：将同步组折叠为节点后检查有向图无环。这样避免通过其他语言绕回上游。不同概念可以采用不同机制。

| 显式状态 | 界面 | 下次讲解 | 跨语言传播 |
|---|---|---|---|
| `understood` | 已读懂 | `full`，完整讲解 | 覆盖并阻断经此知识点的自动推导 |
| `familiar` | 已熟悉 | `brief`，精简提示 | 覆盖并阻断经此知识点的自动推导 |
| `directMastered` | 已掌握 | `skip`，跳过语法教学 | 按允许的规则作为同步或继承来源 |
| `overrideUnmastered` | 设为未掌握 | `full`，完整讲解 | 覆盖并阻断经此知识点的自动推导 |

未标记的知识点采用有效推导状态，无推导时完整讲解。旧 SQLite 记录中的 `directMastered` 与 `overrideUnmastered` 沿用原值和语义。

教学请求用 `unlearned` 区分无推导的未标记项和 `overrideUnmastered`，用 `understood` 表示已读懂，用 `familiar` 表示已熟悉及推导后只需速览的项，用 `mastered` 表示跳过讲解的项。默认配额为 6 课。本次命中的未学项全部完整讲解，余量优先留给已读懂的完整讲解，再留给已熟悉的速览。熟悉度记录沿用原有语义。因配额未展开的项仍进入本次知识点列表，可按需展开。

### 3.3 内置规则与白名单

缩写：B=条件、循环、函数、递归；T=三元；O=类与对象；G=泛型；I=接口；M=指针与引用基础；W=位运算；S=静态类型基础；C=集合；P=模块概念。只有两侧存在映射才生效，以下是保守默认值；不推断源语言更高级就必然会目标语言。保留原推荐边及状态，补齐原图遗漏的两边。

| 源 → 目标 | 默认 | 白名单 |
|---|---|---|
| TypeScript → JavaScript | 开启 | B,T,O,C,P + 明确同形 JS/TS 共享项：可选链、空值合并、变量声明、解构展开、模板字符串、数组高阶方法、严格相等、原型链与 this |
| C/C++ → Python | 开启 | B,T,O,C,W |
| C/C++ → Java | 开启 | B,T,O,G,I,W,C |
| C/C++ → Go | 开启 | B,M,W,C |
| Java → Python | 开启 | B,T,O,C,P |
| Java → TypeScript | 关闭 | B,T,O,G,I,S,C |
| Go → Python | 关闭 | B,C,P |
| Rust → C/C++ | 关闭 | B,M,W,G |
| C/C++ → Rust | 关闭 | B,M,W,G |
| C/C++ → JavaScript | 关闭（补齐原图） | B,T,O,W |
| Java → Go | 关闭（补齐原图） | B,G,I,C |
| 自定义任意语言边 | 用户启用 | 默认无，用户选择概念 |

Python 装饰器、Rust 所有权/借用/生命周期/match、Go channel/defer/goroutine、TS 类型收窄与映射类型等仍为独立项。异常处理、异步、闭包、正则方言等语义差异大，默认不跨语言自动完全继承，可手动配置概念级规则。C 和 C++ 保留合并 track，子项标记 dialect，C 的勾选不能自动代表 C++ 模板/RAII 等。TS/JS 同形共享项另设显式共享概念 ID，而非把 TS 类型专属知识反向同步。

### 3.4 MasteryResolver 确定性规则

1. 读取显式记录与规则快照，推导结果只参与计算。
2. 显式记录优先于推导。未标记时有同步结果便显示通用同步，其次显示继承，没有有效来源则按未掌握处理。自动推导保留全部有效来源。
3. 直接掌握记录可触发双向同步，直接掌握和有效同步结果可沿 DAG 中允许该概念的边传播。中间节点没有对应知识点，或显式标记为已读懂、已熟悉、未掌握时，该路径停止传播。其他独立路径仍可到达下游。继承结果不会成为双向同步来源。
4. 关闭规则或清除显式记录后重新计算，仍有有效路径时保留推导。禁用同步时保留显式记录，撤销纯同步推导。删除自定义清单时提示关联边与知识状态，在事务中删除或归档相关记录。
5. 按显式档位或有效推导策略将结果映射为 `full`、`brief` 或 `skip`。复习与手动展开保留原记录。状态或规则改变后重新计算，后续请求按新的教学深度使用缓存。

测试覆盖 A→B→C、多来源、无概念映射、环检测、关闭规则、两种推导策略、框架隔离，以及已读懂与已熟悉的讲解映射、推导覆盖和传播阻断。旧持久化记录须保留解析结果。

## 4. 清单扩展、框架与知识点粒度

原十套清单全部保留。补充二级项：变量/赋值、类型、比较/逻辑、运算符、作用域、数组/链表/栈/队列/树/哈希表、函数调用/关键字参数/链式调用；Python 缩进、属性访问；Shell 基本命令与参数、退出码；Git add/commit/push/status/restore。Lambda/闭包/捕获、异常/错误值/传播分别细分，避免仅凭概念同名判定语法相同。保留原大类并标明父子关系，不把未掌握父类强制当作所有子项未知；父类勾选是明确的批量操作。

框架清单独立 track，可按常用框架在 Onboarding 或设置页启用；预置至少：
| 框架 | 初始教学项（可扩展） |
|---|---|
| PyTorch | Tensor 创建/索引/shape、广播写法、nn.Module、forward、autograd、optimizer、DataLoader、device/dtype、no_grad、链式调用 |
| Transformers / PEFT | from_pretrained、Tokenizer、BatchEncoding、generate 参数、TrainingArguments、Trainer、LoraConfig、get_peft_model、保存/加载适配器 |
| LangChain / LangGraph | Runnable、管道组合、invoke/stream、PromptTemplate、消息、工具调用、状态图、节点/边、checkpoint 的 API 写法 |

框架项可按版本/模块区分，不暗示用户熟悉算法即熟悉 SDK。可自定义框架及条目，AI 根据代码提出候选；用规范化名称、track、别名及语义匹配去重，不直接信任模型生成的 ID，不自动标记已掌握。用户一键收录并可同时确认学会。已知别名映射到稳定 ID；内置项更新保留 ID，拆分时旧状态仅迁移至语义确实等价的项，其他让用户确认。

## 5. 复习、临时教学与知识迁移

- 手动展开已掌握项：会话内 forceExplainTopicIds，允许复用已存在解释，不改变掌握记录；可收起并恢复默认。继承项显示来源与策略。
- 知识点复习：知识库按语言/框架查看已掌握项与最近学习记录，打开原有解释或生成例子；复习不自动取消掌握。用户点击「恢复未掌握」写入 override（适用时），可恢复自动推导；不做强制间隔复习或自动遗忘。
- 导出版本化 JSON，包括画像、教学语言、继承策略、清单、知识点、别名、熟悉度与未掌握覆盖、同步组、DAG 边与白名单、复习记录。默认不导出原文历史、缓存、API Key 或本机界面偏好。导入先预览新增项、冲突与无效规则，默认按稳定 ID 合并。冲突保留本地显式状态，用户可选择导入值或确认替换。防环及 Schema 校验通过后以单一事务提交，失败全部回滚。导入后的请求按新状态使用缓存。
