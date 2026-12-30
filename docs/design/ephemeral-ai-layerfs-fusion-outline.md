# LayerFS 融合计划大纲

Date: 2026-12-21
Status: Draft。方向与优先级已定，各步骤待细化成可执行的计划

本文是把开源项目 LayerFS 的核心机制融合进 agent-drive 的统一计划。正文是计划本身，背景对照放在附录。

名词约定：

- **LayerFS** 指 [Ephemeral-AI-Lab/layerfs](https://github.com/Ephemeral-AI-Lab/layerfs)（Rust）。
- agent-drive 自己的分层功能写作 **`fs layer`**，对应 [Layered Filesystem V1 Design](./layered-filesystem-v1-design.md) 和 [LayerFS CoW Fork](./layered-filesystem-cow-fork-design.md)。
- **内容根**：一个文件内容的不可变标识，即它的 `ObjectId`。
- **提交台账**：每次 layer 提交对 main 做了什么的记录，每条路径一行，含提交前后的内容根。

所依据的版本：

- agent-drive：`beta` 分支的 `1015047`。
- LayerFS：`main` 分支的 `b79456553`（2026-12-21）。

---

## 1. 要做什么

在 agent-drive 现有的模型上吸收 LayerFS 的四样东西：内容寻址对象、合并规则、提交契约、面向 agent 的接口。目标是让 `fs layer` 成为多个 agent 可以安全并行使用的工作区：

- 提交是原子的，可以撤销，能查到是谁改了什么。
- 冲突不会毁掉工作，agent 可以自己解决后再次提交。
- agent 的每一次调用之后都能回滚。
- 相同的内容只存一份。
- 每一步的效果都用同一个多 agent 实验量化。

## 2. 不做什么

- 把 main 改成不可变的树，或给 main 的表加版本。
- Branch 作为一等对象，main 只读、只能 publish。
- LayerFS 的本地 overlay（每个工作区一个 SQLite 文件）。
- LayerFS 的 control 层、SQLite 和 PostgreSQL 的 Store 后端、macOS 的 loopback NFS 路由、备份到 bucket。
- 与 LayerFS 的字节格式兼容。
- 大提交对读者原子（附录 D 的第 3 档）。

## 3. 方案

保留 agent-drive 的模型，即可变的当前态 main 加服务端的 entry 日志 overlay，只把文件内容换成 LayerFS 的不可变对象。

理由是 LayerFS 的优势分两类：

- **来自"文件内容不可变"**：去重、大文件小改、便宜的旧版本引用（可用作合并基准、撤销、历史）、提交时只改指针。
- **来自"目录树不可变"**：快照隔离、提交成本与改动量无关、整棵树的 fork 和时间旅行。

agent-drive 的痛点几乎都属于第一类（见附录 B）。文件内容可以不可变，而 main 的命名空间保持可变：`contents` 行不再指向随机 key 的整对象，改为指向一个内容根。

```text
agent + client                     agent-drive-server              storage
+--------------------------+       +----------------------+   +--------------+
| MCP tools / CLI / FUSE   | HTTP  | main: path rows      |   | TiDB         |
| layer handler (lazy)     |<----->| layer: entry log     |<->|  main rows   |
|  index: path -> root     |       | commit: ledger,merge |   |  entry log   |
|  object cache (ObjectId) |       | objects: has/put/get |   |  ledger      |
|                          | blobs |                      |   |  objects     |
|                          |------>|                      |<->| S3           |
+--------------------------+       +----------------------+   |  objects     |
                                                              +--------------+
```

放弃的备选是在 agent-drive 里并行新建一个带版本的子系统，完整采用 LayerFS 的 Branch 和 Commit 模型。它能拿到第二类优势，但两套模型要长期并存，搜索、SSE、quota 都要重新接。详见附录 E。

## 4. 已定的决策

| 决策 | 选择 | 理由 |
| --- | --- | --- |
| 模型 | 保留可变的 main 和服务端 overlay | 痛点属于"内容不可变"一类；main 的搜索、SSE、quota、缓存照常工作；"换 sandbox 不丢"的承诺不变 |
| 顺序 | 面向 agent 的接口和多 agent 实测最先做 | 先量出现有实现的基线，之后每一步用同一个实验复测；任何时候停下来都有可演示的接口和数字 |
| 内容寻址 | 先做整文件对象，切块后做 | 三路合并和撤销只需要"旧版本的内容还在" |
| 提交 | 单事务加路径数上限，分批提交后做 | 原子、可撤销、可追溯已经够 agent 工作流用 |
| 合并 | 在服务端逐路径执行，基准是内容根 | 只有一份实现；不需要不可变的目录树 |

## 5. 路线图总览

| # | 步骤 | 阶段 | 依赖 | 完成后能演示什么 |
| --- | --- | --- | --- | --- |
| 1 | 面向 agent 的接口 | A | 无 | agent 只靠 MCP 工具完成建 layer、改文件、打 checkpoint、提交 |
| 2 | 多 agent 实测与基线 | A | 1 | 一条命令重跑实验，产出指标表和基线报告 |
| 3 | 整文件内容寻址 | B | 无 | 同样的字节总得到同样的 ID |
| 4 | 对象存储与 main 的新内容布局 | B | 3 | 同一内容写两次只存一份 |
| 5 | layer entry 改存内容根，客户端惰性读 | B | 4 | 挂载大 layer 时客户端内存不随字节数增长 |
| 6 | 原子提交与提交台账 | C | 5 | 提交原子、可撤销、可追溯 |
| 7 | 逐路径三路合并与冲突规则 | C | 6 | 冲突不毁工作，agent 解决后可再次提交 |
| 8 | checkpoint 的回滚与比较 | C | 5 | 回到任意一次调用之后的状态 |
| 9 | 统一回收 | D | 5 | 放弃 layer 后空间可以回收 |
| 10 | 增量 pack | D | 4 | 第二次 pack 只上传变化的部分 |
| 11 | 切块与局部编辑 | 后做 | 4 | 大文件小改只上传对应的块 |
| 12 | 增量压缩 | 后做 | 9 | 多个版本占用接近改动的大小 |
| 13 | 分批提交 | 后做 | 6 | 超过上限的 layer 也能提交 |
| 14 | main 的变更日志带旧版本引用 | 可选 | 6 | layer 读到 fork 时刻的 main |

每个阶段结束时系统都可用：

- **阶段 A**：agent 可以通过 MCP 使用现有的 `fs layer`，并有一份基线报告。
- **阶段 B**：layer 的内容去重，客户端惰性读。提交的行为不变。
- **阶段 C**：提交原子并可撤销，冲突可解决，checkpoint 可回滚。
- **阶段 D**：空间可以回收，换 sandbox 的成本与变化量成正比。

## 6. 步骤

### 阶段 A：接口与基线

#### 步骤 1：面向 agent 的接口

- 借鉴：
  - 一张调用表：CLI、SDK、MCP 用同样的参数、返回和拒绝。
  - 拒绝体带 `fix`，只在确有一条可运行的命令时才给。
  - 每个调用带 caller，记录在提交上。
  - MCP 分 work 和 admin 两档。
  - 输出有界：冲突只列前 20 条，命令输出只回末尾。
  - 每个工作区只有一个写者。
- 落点：
  - 新增 `agent-drive mcp` 子命令，走 stdio，用官方的 `modelcontextprotocol/go-sdk`，包装现有的 layer 和文件 API。仓库里目前没有 MCP 代码。
  - caller 取自 scoped token 的身份。LayerFS 的 caller 只是标签，agent-drive 可以校验。
  - 变更类调用带幂等键。`fs_layer_events.idempotency_key` 列已经存在，但没有使用。
  - `docs/skills/agent-drive.md` 增加 layer 工作流的规则。
  - 后面每一步新增的能力都同步进这套接口。
- 完成标志：
  - 一个现成的 agent harness 只靠这套工具就能完成"建 layer、改文件、打 checkpoint、提交"。
  - 每种拒绝都带 agent 可以直接执行的下一步。

#### 步骤 2：多 agent 实测与基线

- 借鉴：
  - LayerFS 多 agent 实测的指标：调用总数、被拒比例及原因、发布竞争。
  - 它的教训：防御性的清理脚本会制造被拒调用；合并干净不等于能编译；发布前的检查太长会输掉竞争。
- 落点：
  - 一个可重复的实验：N 个 agent 各自在一个 layer 上，对同一个真实仓库做互有交叠的任务。
  - 指标：
    - 调用总数、被拒比例与原因。
    - 冲突率、自动合并成功率、提交成功率、回滚次数。
    - 从挂载到第一条命令的时间、上传字节数。
  - 先在现有实现上跑出基线，之后每完成一步复测一次。
  - 实验放在 `examples/` 下，结果写成一份报告。
- 完成标志：
  - 一条命令能重跑实验并产出指标表。
  - 基线报告列出现有实现的具体失败案例。

### 阶段 B：内容寻址底座

#### 步骤 3：整文件内容寻址

- 借鉴：`ObjectId` 是带域分隔符的 BLAKE3；每个值只有一种规范编码；对象带类型标记。
- 落点：
  - 新的纯算法包，不做 I/O。BLAKE3 用已在 `go.mod` 里的 `zeebo/blake3`。
  - 先只有"整文件"一种对象。切块留到步骤 11，对象格式为它留出类型标记。
- 完成标志：同样的字节总得到同样的 ID；编解码往返一致。

#### 步骤 4：对象存储与 main 的新内容布局

- 借鉴：
  - 发布对已存在的对象是先写者胜。
  - 先把对象写好，再登记元数据。
  - 读取时按 `ObjectId` 校验内容。
- 落点：
  - 对象以 `ObjectId` 为键。小对象放租户库的新表，大对象放 S3，分界沿用现在的 50 KB。去重范围限于租户内。
  - 服务端提供批量的"查缺、写入、读取"接口。
  - 新增一个 `content_layout` 取值，`contents` 指向内容根。
- 完成标志：同一内容写两次只存一份；main 上用新布局的文件读写正常。

#### 步骤 5：layer entry 改存内容根，客户端惰性读

- 借鉴：按 `ObjectId` 的缓存在多个工作区之间共享。
- 落点：
  - `fs_layer_entries` 增加两列：内容根，以及该路径离开 main 时的内容根。后者沿 fork 链继承。新 entry 不再写 `content_blob`，旧 entry 照旧读取。
  - 客户端的 layer 扩展只保留索引。正文按对象读，磁盘缓存按 `ObjectId`，main 与 layer 共用。
  - 事件按 seq 增量回放，不再全量恢复。
  - 现有的提交路径改为按内容根写入 main：目标文件的内容指针换成内容根。`extent` 布局的目标沿用现在的拒绝。
- 完成标志：同一内容保存两次只上传一次；挂载大 layer 时客户端内存与 entry 数成正比，与字节数无关。

### 阶段 C：提交、合并与回滚

#### 步骤 6：原子提交与提交台账

做到附录 D 的第 1 档。

- 借鉴：
  - fused commit：数据先写好，在一个事务里断言期望状态并写元数据。
  - capture：提交计划是一个封闭的边界，之后的写入不受影响。
  - installed floor：提交后工作区继续可用。
  - attempt 幂等键：回复丢失后重试，不会提交两次。
- 落点：
  - 提交计划是 layer 的 entry 日志里 seq 不超过 S 的部分。
  - 一个事务里完成：逐路径比较 main 当前的内容根与期望值，更新 `inodes`、`contents`、`file_nodes`，写台账，把 layer 标成已提交。
  - 路径数超过上限时拒绝，并给出拆分 layer 的修复建议。上限沿用现有的 20000 条。
  - 语义文本、quota、SSE、回收入队都移到事务之后，走现有的 outbox。
  - 提交完成后，S 成为 layer 的水位，S 之后的 entry 继续有效。
- 完成标志：
  - 提交要么全部生效，要么完全不生效。
  - 客户端重试不会提交两次。
  - 能列出一次提交改了哪些路径，并能撤销它。
  - 内存快照预算和 `committing` 卡死不复存在。

#### 步骤 7：逐路径三路合并与冲突规则

- 借鉴：
  - 判定顺序：先比三方是否相同，再查 `.lww`，再做文本合并。
  - 冲突类型：Content、AddAdd、Binary、TooLarge、ModifyDelete、DeleteModify、Type。
  - `.lww` 是树根的 gitignore 语法文件，命中的路径取 mtime 较新的一侧。
  - 冲突时什么都不写；带标记的结果装进工作区，标记还在时拒绝再次提交。
- 落点：
  - 提交时，对 main 已变的路径做判定。
  - 基准取该路径在 fork 链上第一次离开 main 时的内容根。main 当前内容若等于该路径在链上的某个历史版本，直接取 layer 的版本。
  - 合并干净的结果写成 layer 的新 entry，再提交。
  - 有冲突时 layer 留在 `active`，带标记的文件写成 entry，冲突列表通过步骤 1 的接口返回。
  - main 上旧布局的文件，基准引用的是它的旧对象 key，回收要认得这个引用。
- 完成标志：
  - 两个 layer 改同一文件的不同行，都能提交。
  - 改同一行时，后提交者得到冲突列表，layer 可以继续编辑并再次提交。
  - 父层先提交之后，子层不误报冲突，也不静默覆盖。

#### 步骤 8：checkpoint 的回滚与比较

- 借鉴：
  - agent 的每一步都是一个可以回去的点。
  - 回到旧状态的两种方式：从那个点另开一条线，或者把旧版本的路径拷回来。
  - 比较结果按 added、removed、modified 分类。
- 落点：
  - checkpoint 仍是 entry 日志上的水位，不复制数据。
  - 新增三个能力：列出 checkpoint；比较两个 checkpoint，或比较 layer 与 main；回滚到某个 checkpoint。
  - 回滚在日志里追加一个重置标记，不删历史，子层的钉住不受影响。
  - 步骤 1 的接口在每次变更类调用之后自动打 checkpoint。
- 完成标志：agent 连续做 5 次调用后，能回到第 3 次之后的状态；能列出某一次调用改了哪些路径。

### 阶段 D：回收与增量 pack

#### 步骤 9：统一回收

- 借鉴：从存活的根出发做标记；登记意图以阻止回收；对象在回收前只增不改。
- 落点：
  - 根集合有四类：main 的 `contents`、存活 layer 的 entry（含基准引用）、保留期内的台账、pack 清单。
  - layer entry 在没有子层钉住时物理删除。
  - 做成 leader 门控的 worker，接入现有的 fork 推迟守卫，因为 `ctx fork` 共用 S3 命名空间。
  - quota 区分逻辑字节和物理字节。
- 完成标志：放弃一个 layer 后空间可以回收；被子层钉住的父层 entry 不被删除。

#### 步骤 10：增量 pack

- 借鉴：不可变的目录树对象；按对象 ID 剪枝的 tree diff；依赖随挂载而来。
- 落点：
  - `pack` 把本地层存成一棵树快照，只上传变化的文件；保留现有清单里的 link 信息。
  - `unpack` 可以并行恢复，也可以惰性恢复。
  - 同一个 profile 和 root 可以保留多个快照，不再是后写覆盖前写。
- 完成标志：第二次 pack 只上传变化的部分；新的 sandbox unpack 之后依赖可用。

### 后做

#### 步骤 11：切块与局部编辑

- 借鉴：
  - 128 KiB 以上的文件用 FastCDC 切成 8–32 KiB 的块，再用 extent B+tree 索引。
  - 局部编辑只对编辑范围重新切块。
  - 不 copy-up：一次写只存自己的字节，没写到的区间继续引用 base 的块。
  - 小对象按 256 KiB 打成 pack，一次读取带回相邻对象。
- 落点：
  - FastCDC 自己实现，参数冻结。
  - 新布局的覆盖写改走"按区间编辑"的接口，取代固定 part 的 `PatchFile`。客户端已有脏区间。
- 完成标志：在文件头部插入一个字节后，大部分块 ID 不变；对 1 GB 文件改 4 KB，只上传对应的块。

#### 步骤 12：增量压缩

- 借鉴：以旧版本为前缀的 zstd 压缩，只有严格更短才采用，链深有上限；相似文件用 min-hash 签名找基准。
- 落点：
  - 用 `klauspost/compress` 的 `WithEncoderDictRaw`。它是纯 Go，符合 `CGO_ENABLED=0`。
  - 旧版本直接取 entry 的基准内容根。
  - 排在步骤 9 之后，因为增量链让对象互相依赖。
- 完成标志：同一文件的多个版本占用接近改动的大小。

#### 步骤 13：分批提交

做到附录 D 的第 2 档。单批提交就是步骤 6，两者共用同一套台账。

- 借鉴：
  - custody 和 settle：结果不明时保留现场，先查清再继续，不盲目重试。
  - op intent 的 Busy 和 Unresolved。
  - publish lane，缩小到子树范围。
- 落点：
  - 每批一个事务，同时写台账并推进 layer 行上的游标。
  - 顺序：先把子树标成提交中，再只读地预检全部路径，然后分批应用。提交中该子树的直接写入返回 Busy。
  - 预检之后仍有路径断言失败时，凭台账回滚已应用的批次。
  - 崩溃后由 leader 门控的 worker 从游标继续。
- 完成标志：提交中途杀掉服务端，重启后提交自动完成，main 与 layer 的视图一致。

#### 步骤 14（可选）：main 的变更日志带旧版本引用

- 目的：layer 可以读到 fork 时刻的 main，换回快照隔离；保留期内可以查看 main 的任意时刻。
- 落点：`fs_events` 的每条变更带上前后内容根；layer 记录 fork 时的 seq。
- 这一步会推翻 CoW fork 设计文档里"fork 时不冻结 main"的 non-goal，需求出现时再做。

## 7. 对外接口与 schema 的变化

不新增服务、凭据和环境变量。

| 步骤 | 命令与接口 | schema | 依赖 |
| --- | --- | --- | --- |
| 1 | 新增 `agent-drive mcp` 子命令；更新 `docs/skills/agent-drive.md` | 无，使用已有的 `idempotency_key` 列 | 新增 `modelcontextprotocol/go-sdk` |
| 2 | `examples/` 下新增实验 | 无 | 无 |
| 3 | 无 | 无 | `zeebo/blake3` 从间接依赖变成直接依赖 |
| 4 | HTTP 新增对象的批量查缺、写入、读取 | 新增对象表；`content_layout` 新增一个取值 | 无 |
| 5 | 无 | `fs_layer_entries` 加两列 | 无 |
| 6 | 新增列出提交、查看提交、撤销提交；超限的提交从 413 改为带 `fix` 的拒绝 | 新增提交台账表 | 无 |
| 7 | 提交的返回增加冲突列表；约定树根的 `.lww` 文件 | 无 | 无 |
| 8 | 新增列出 checkpoint、比较、回滚到 checkpoint | entry 的 `op` 新增一个重置标记取值 | 无 |
| 9 | 新增回收 worker | quota 记账增加物理字节 | 无 |
| 10 | pack 清单升一个格式版本 | 无 | 无 |

步骤 4、5、6、9 会改动 `agent-drive-server schema dump-init-sql` 的 golden 输出，届时外部的 schema 定义需要同步更新。

## 8. 验证方式

- 每一步都跑 `make lint` 和 `make test TEST_PKGS=...`。
- 每一步都用步骤 2 的实验复测，并把指标追加到报告里。
- 规范编码加 fuzz；步骤 11 的切块器也加 fuzz。
- 合并判定按 LayerFS 的判定表写成表驱动测试。
- 提交加 failpoint："事务成功但回复丢失"。步骤 13 再加"第 k 批提交后崩溃"。
- MCP 接口加端到端测试：每种拒绝都断言返回体里有 `fix` 或明确的原因。

## 9. 风险

- **进度**：存储的步骤可能占掉全部时间。
  - 应对办法是把步骤 1 和 2 排在最前，并且每一步都复测。
- **技术上最脆弱的假设**：写入 main 可以只改元数据。
  - 它要求提交的全部副作用（语义文本、quota、SSE、回收入队）都能移到事务之后。
  - 现在的文件写入事务会同时写 `content_text`，这条路径要改。
- **单事务的上限**：附录 D 里的 20 到 40 MB 是估算。细化步骤 6 时要实测每条路径占用的事务字节数，以及 TiDB Cloud Starter 上能通过的最大提交。
- **CoW fork 设计文档的 non-goal**：[LayerFS CoW Fork](./layered-filesystem-cow-fork-design.md) §1.2 把 merge 列为 non-goal。
  - 本计划只碰这一条，而且是 layer 对 main 的提交时合并，不是 layer 之间的合并。
  - "不给 main 表做版本化"、"不挂 layer 时行为与今天一致"都保持不变。
- **回滚**：步骤 1 到 5 只新增接口、布局和列。步骤 6 替换提交路径，是第一个改变现有行为的步骤。

## 10. 待定事项

都由 steve 决定，在细化对应步骤时定。

| 事项 | 建议 | 什么情况下改主意 | 何时定 |
| --- | --- | --- | --- |
| 实测用哪个 agent harness | 用支持 MCP 的现成 harness，这样测的是 agent-drive 的接口 | 如果需要展示自己写的 agent 循环，再加一个自研的最小 harness | 步骤 2 |
| MCP 默认暴露哪些工具 | 默认只给 layer 和文件工具，挂载和租户管理放 admin 档 | 如果实测里 agent 需要自己挂载，再放开 | 步骤 1 |
| 小对象放哪 | 小对象放租户库，大对象放 S3 | 如果库的容量成本比读延迟更要紧，全部放 S3 | 步骤 4 |
| 新布局的启用范围 | 先按 profile 或挂载参数启用，再考虑设为默认 | 如果想让所有文件都去重，要给存量文件设计转换 | 步骤 4 |
| db9 provider 是否同步支持 | 先只做 TiDB 系 | 它决定新表要写几套 schema | 步骤 4 |
| pack 快照的树模型 | git 式的路径 Merkle 树 | 如果要让 hardlink 在恢复后仍是同一个 inode，改用 LayerFS 的 serial inode 表 | 步骤 10 |

---

## 附录 A：两个仓库的对比

两个项目的词汇很像（layer、fork、checkpoint、commit、冲突检测），底层模型却相反。

| 维度 | LayerFS | agent-drive 现状 |
| --- | --- | --- |
| 历史 | Commit 不可变；Branch 是指向 Commit 的指针；fork 只写一行 | main 原地更新，旧对象 7 天后回收，commit 不可撤销 |
| 内容存储 | BLAKE3 内容寻址；128 KiB 以上用 CDC 切成 8–32 KiB 的块；zstd 加前缀增量 | 随机 key 的整对象；没有内容哈希和去重 |
| 目录 | 按 inode serial 的 B+tree，加每目录一棵 B+tree；未变的子树不重写 | 路径行（`file_nodes`）；rename 目录的成本与后代数成正比 |
| 工作区 | committed root 加本地 overlay；写入不 copy-up；提交后可继续用 | `--layer` 挂载：活的 main 加服务端 entry 日志；每次保存上传整个文件；客户端把整个 overlay 读进内存 |
| 并发 | 对 Branch head 做 CAS；head 动了自动三路合并；冲突则什么都不写 | 逐路径比较文件 revision；子层提交实际是后写者胜；没有合并；`conflicted` 是死状态 |
| 依赖与构建产物 | 全部提交进 Store，下次挂载直接可用 | profile 把 `node_modules` 等留在本地，`pack` 整包 tar.gz 上传 |
| agent 接口 | 一张调用表，CLI、Node、MCP 共用；拒绝时附带修复命令；无认证 | CLI、HTTP、多语言 SDK；有 scoped token；没有 MCP |
| 部署形态 | 无服务端，调用方直接打开 SQLite 或 PostgreSQL | 多租户服务端，每租户一个库 |

## 附录 B：agent-drive 的痛点与解法

| 痛点 | 根因 | 解法 | 步骤 |
| --- | --- | --- | --- |
| 冲突检测弱：子层后写者胜，没有合并，`conflicted` 是死状态 | base 声明只是一个 revision 整数，没有保留 base 的内容 | entry 记录路径离开 main 时的内容根，逐路径三路合并；有冲突时不写 main，layer 留在 `active` | 7 |
| commit 不是原子的，回滚靠 256 MiB 的内存快照，崩溃后卡在 `committing` | 写入 main 要搬字节，旧版本也是字节 | 写入 main 只改元数据，放进一个事务；旧版本只是指针，写进提交台账 | 6 |
| main 没有历史，commit 不可撤销 | 原地覆盖 | 提交台账记录每条路径的前后内容根；反向应用即撤销 | 6 |
| checkpoint 只是水位，不能回滚，不能比较，不能列出 | 只做了打点 | 增加列出、比较和回滚到某个 checkpoint | 8 |
| 每次保存上传整个文件，entry 内联 LONGBLOB，没有去重 | 内容按"整对象加随机 key"存 | entry 只存 32 字节的内容根；相同内容只存一份 | 3–5 |
| 客户端把整个 overlay 读进内存，每秒轮询后全量恢复 | entry 自带正文，没有按对象的缓存 | 客户端只保留"路径到内容根"的索引；正文惰性读；事件按 seq 增量回放 | 5 |
| layer 没有回收，对象泄漏 | 没有统一的引用模型 | 按可达性回收 | 9 |
| `pack` 是整包 tar.gz | 没有增量 | pack 改成不可变的 Merkle 树快照 | 10 |
| 大文件小改要重传 8 MiB 的 part | 粒度是固定 part | 切块之后只对编辑范围重新切块 | 11 |

被覆盖的旧对象现在本来就保留 7 天才回收，`fs_events` 也保留 7 天，只是两者之间没有引用关系。提交台账补上的就是这层关系。

## 附录 C：吸收了哪些 LayerFS 设计

| LayerFS 的设计 | 在本计划里的形态 | 步骤 |
| --- | --- | --- |
| 一张调用表、MCP、work 和 admin 两档 | `agent-drive mcp` 包装现有 API | 1 |
| 拒绝附带修复命令、输出有界 | 原样 | 1 |
| caller | 取自 scoped token，可以校验 | 1 |
| 多 agent 实测的指标与教训 | 同一个实验反复复测 | 2 |
| 内容寻址对象：BLAKE3 `ObjectId`、规范编码 | 先只有整文件对象 | 3 |
| 先写者胜的发布、读取时校验 | 小对象放租户库，大对象放 S3 | 4 |
| 按 `ObjectId` 的共享缓存 | main 与 layer 共用磁盘缓存 | 5 |
| fused commit | 一个事务，逐路径断言内容根 | 6 |
| capture 与 installed floor | 提交计划是 seq 不超过 S 的 entry；S 成为水位 | 6 |
| attempt 幂等键 | 重试不会提交两次 | 1、6 |
| main 上的 Layer 时间线 | 提交台账，只有记录，没有不可变的树 | 6 |
| 三路合并判定表、冲突类型、文本合并与标记 | 逐路径执行，不按 serial | 7 |
| `.lww` | 原样 | 7 |
| 冲突时什么都不写，标记装进工作区 | layer 留在 `active`，标记写成 entry | 7 |
| 每一步都是可以回去的点 | 每次变更类调用后打 checkpoint，可回滚 | 8 |
| 从存活根出发的回收，意图阻止回收 | 根集合换成 agent-drive 的四类引用 | 9 |
| 不可变目录树与按 ID 剪枝的 diff | 只用于 pack 快照 | 10 |
| 依赖随挂载而来 | 增量 pack 代替整树提交 | 10 |
| CDC 切块、extent 树、局部编辑、不 copy-up | 原样 | 11 |
| pack 与定位 | 随切块一起引入 | 11 |
| 前缀增量压缩、链深上限、相似度签名 | 原样 | 12 |
| custody、settle、op intent、publish lane | 分批提交的失败处理 | 13 |

拿不到的部分：

- **快照隔离**：layer 里没碰过的路径读到的仍是活的 main。步骤 14 可以换回这一条。
- **与改动量无关的提交**：提交成本与 overlay 的路径数成正比，超过上限的提交在步骤 13 之前会被拒绝。
- **整棵树的 fork 和任意时刻的 main**：只能靠租户级的 `ctx fork`，或在台账保留期内反向应用。
- **rename**：大目录 rename 仍与后代数成正比；合并时跟随 rename 只能靠 `inode_id` 部分做到。
- **Branch 之间的合并**：layer 仍然只能提交到 main。

## 附录 D：提交原子性的三档

查到的事实（2026-12-21，TiDB 官方文档）：

- 自建 TiDB：单事务默认上限 100 MiB，可以调到 1 TB；单行默认 6 MiB。
- TiDB Cloud Starter：文档只写了"事务不能超过 30 分钟"，没有写大小上限。配置文件不能改，只能实测。
- TiDB 的 bulk DML 不受事务大小限制，但只支持单条自动提交语句；在 Starter 上 `tidb_dml_type` 是只读的。
- `db9` provider 是 PostgreSQL，没有单事务的硬上限。

按 schema 粗算（没有实测）：修改已有文件每条路径约 1 KB，新建约 2 KB。现有上限 20000 条路径对应 20 到 40 MB。

| 档 | 做法 | 得到什么 | 代价 | 在计划里 |
| --- | --- | --- | --- | --- |
| 1 | 单事务，加明确的路径数上限 | 完全原子 | 超大的 layer 提交不了 | 步骤 6 |
| 2 | 超限时分批前滚 | 任意大小都能提交，最终要么全成要么全不成 | 读者在几秒内能看到半提交 | 步骤 13，后做 |
| 3 | 发布与落盘分开：提交只标记 layer 为"已发布、待折叠"，读 main 时叠加它，后台折叠 | 任意大小都原子，读者看不到半提交 | main 的每次读写都要先查有没有未折叠的 layer | 不做 |

第 3 档就是 LayerFS 的 Layer 概念，改动面最大，只有当"大提交也必须对读者原子"成为硬需求时才考虑。

## 附录 E：备选，并行的带版本子系统

在 agent-drive 里并行新建一个带版本的存储子系统，完整采用 LayerFS 的 Project、Branch、Commit 模型，现有的平盘和 `fs layer` 不动。

什么情况下选它：

- layer 需要稳定的 base，比如长时间跑测试时不能看到 main 的变化，而步骤 14 不够用。
- 需要长期存在的 Branch，以及 Branch 之间互相合并。
- 大提交必须对读者原子。
- 目标是复现 LayerFS 的整体架构本身。

步骤概要：

| 步骤 | 内容 |
| --- | --- |
| 1 | 内容寻址对象与文件表示，同本计划的步骤 3 加步骤 11 |
| 2 | 对象的物理存储，同本计划步骤 4 的前半 |
| 3 | 文件系统树与快照：根对象、inode 表、每目录一棵 B+tree；`project init` 导入目录 |
| 4 | 历史模型与不挂载的文件调用：Project、Branch、Commit、publication；对单个 Branch 做 CAS |
| 5 | Workspace 挂载：committed root 加本地 overlay；capture、construct、publish、install |
| 6 | 按 serial 的三路合并与冲突规则 |
| 7 | agent 工作流：整个挂载连同依赖一起提交，替代 `pack` |
| 8 | 回收与增量压缩 |
| 9 | 与现有模型的收敛：publish 回 main；`fs layer` 的去留 |

它的主要代价：

- 未提交的改动只在本地，靠频繁提交获得持久性。"close 或 fsync 之后换 sandbox 不丢"的承诺要重新定义。
- 语义搜索、SSE、quota 都要到第 9 步才接上。
- 按对象惰性读 base 要在 HTTP 加 S3 的往返下足够快，否则 `node_modules` 这类小文件树会被拖垮。
- 两套模型要并存到第 9 步。
