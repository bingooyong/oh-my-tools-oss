# 桌宠宠物包与 Agent 状态桥 · Desktop Pet Packs & Agent Status Bridge

> 面向对象：桌宠模块的开发者、集成方与第三方宠物包作者。
> 语言约定：正文中文，术语与命令保留英文；文末附英文速查版。

---

## 1. 功能概览 · What this is

MacDevPilot 的桌宠（desktop pet）是一个**只读的本机状态锚点**：它把 Services、Ports、Clipboard Secret Guard、Smart Break 与外部 Agent 态势压缩成桌面角落一个可余光扫视的像素角色。

- **纯 Swift + AppKit**：`NSPanel` + `CALayer`，最近邻整数倍缩放，**0 新增进程、0 Electron/WebView**。
- **默认关闭**：关闭时 0 窗口、0 定时器、0 订阅；`idle` / `sleeping` 状态 **0 fps** 静态帧。
- **原创角色**：内置 4 套 100% 原创像素包，不复制任何第三方精灵图或商标。

### 1.1 内置宠物包 · Built-in packs

| 包 ID | 显示名 | 源图尺寸 | 缩放 | 说明 |
| --- | --- | --- | --- | --- |
| `devpilot.pip.aloha` | Pip · 热带花衬衫 | `32×32` | `3×` | 珊瑚琥珀色方块头、顶部青色状态天线、粉色热带花衬衫 + 白色内搭、绿叶印花、牛仔长裤、珊瑚色鞋 |
| `devpilot.pip.hoodie` | Pip · 极客蓝卫衣 | `32×32` | `3×` | 同一轮廓，石板蓝开发者卫衣：连帽、抽绳、袋鼠口袋、青色徽章 |
| `devpilot.pip.astro` | Pip · 宇航头盔 | `32×32` | `3×` | 银白像素头盔 + 深色玻璃面罩 + 发光青色像素眼，白/橙色太空服 |
| `devpilot.nyan.bit` | NyanBit · 极简像素猫 | `32×32` | `3×` | 白奶像素猫、粉色耳内、表情眼、摇动的像素尾巴、项圈铃铛 |

每个包是一个目录，包含 4 个文件：

```
devpilot.pip.aloha.petpack/
├── pet.json      # 清单（schema v1）
├── sprites.png   # 精灵表：4 列 × 8 行 = 128×256 RGBA
├── preview.png   # 首帧预览：32×32 RGBA
└── LICENSE       # MIT
```

### 1.2 精灵表布局 · Spritesheet layout

内置包统一使用 `columns = 4`、`rows = 8`，**行号即状态，列号即帧序**（帧号 = 行 × 4 + 列）：

| 行 | 帧号 | 状态 | 动画 | 画面 |
| ---: | --- | --- | --- | --- |
| 0 | `0` | `idle` | 0 fps | 站立待机，剪影干净 |
| 1 | `4–7` | `working` | 6 fps | 打字挥臂 + 青/金像素代码火花 + 眨眼 |
| 2 | `8–11` | `needsApproval` | 6 fps | 挥手 + 脉冲琥珀色 `?` 提示牌 |
| 3 | `12–13` | `errorUnhealthy` | 6 fps | 惊吓大眼 + 珊瑚红 `!` 告警徽章 |
| 4 | `16–19` | `secretBlocked` | 8 fps | 举起翡翠护盾 + 闪光 |
| 5 | `20–23` | `breakWarning` | 6 fps | 伸展双臂 + 暖金色太阳/茶杯图标 |
| 6 | `24–27` | `celebrating` | 8 fps | 开心跳跃 + 漂浮爱心与星星 |
| 7 | `28` | `sleeping` | 0 fps | 蜷缩闭眼 + 像素 `Zzz` |

`pet.json` 中的 `frames` 是**帧号数组**，`fps = 0` 表示该状态是静态帧（不启动任何动画定时器）。

### 1.3 `pet.json`（schema v1）

```json
{
  "schemaVersion": 1,
  "id": "devpilot.pip.aloha",
  "displayName": "Pip · 热带花衬衫",
  "author": "MacDevPilot",
  "license": "MIT",
  "sourceSize": { "width": 32, "height": 32 },
  "defaultScale": 3,
  "spritesheet": { "file": "sprites.png", "columns": 4, "rows": 8 },
  "states": {
    "idle": { "frames": [0], "fps": 0 },
    "working": { "frames": [4, 5, 6, 7], "fps": 6 },
    "needsApproval": { "frames": [8, 9, 10, 11], "fps": 6 },
    "errorUnhealthy": { "frames": [12, 13], "fps": 6 },
    "secretBlocked": { "frames": [16, 17, 18, 19], "fps": 8 },
    "breakWarning": { "frames": [20, 21, 22, 23], "fps": 6 },
    "celebrating": { "frames": [24, 25, 26, 27], "fps": 8 },
    "sleeping": { "frames": [28], "fps": 0 }
  }
}
```

- `sourceSize` 是**单帧（单元格）**的像素尺寸，`spritesheet` 的实际像素尺寸必须是 `columns × width` 与 `rows × height`。
- `states` 的键是**受控枚举**，第三方包不得新增或改写状态语义（见 §4 安全边界）。

---

## 2. 隐私与 0-TCC 保证 · Privacy and zero-TCC guarantees

| 保证 | 实现方式 |
| --- | --- |
| **0 新增 TCC 权限** | 不申请 Accessibility / Screen Recording / Input Monitoring / Automation |
| **0 子进程 / 0 出网** | 桌宠进程内读取本机状态，不 fork、不发起网络请求 |
| **气泡只读常量模板** | 100% 编译期常量文案；仅允许受控枚举（服务名白名单 / 端口号 / 规则 ID） |
| **零凭据泄露** | 永不渲染剪贴板原文、`DiagnosticPreview.text`、日志正文、路径或密钥前缀 |
| **零欺骗** | 点击宠物只做“打开既有面板 / 激活 Orca”，永不执行 `stop` / `kill` / `approve` |
| **不静默改外部配置** | 从不写 `~/.claude`、`~/.codex`、`~/.hermes`（严格遵守 `Q-11`） |

### 2.1 `radar.v1.json` 契约 · The read-only agent status bridge

外部 Agent 可以**显式选择**向 MacDevPilot 投递一条状态快照，桌宠只读取、不回写：

- 路径：`~/Library/Application Support/MacDevPilot/AgentStatus/radar.v1.json`
- 权限：目录 `0700`、文件 `0600`；单文件上限 **64 KiB**
- 模式：**只读投影**，桌宠用 `DispatchSource` 文件监控读取，**0 轮询定时器**
- 内容：**只有**任务 ID、Agent 类型与一个状态枚举；**没有** prompt、路径、日志、命令或密钥

```json
{
  "schemaVersion": 1,
  "updatedAtUnix": 1797125657.0,
  "ttlSeconds": 120,
  "agents": [{ "id": "task_1", "kind": "codex", "state": "working" }],
  "totals": { "working": 1, "waitingOnHuman": 0, "succeeded": 0, "failed": 0 }
}
```

`ttlSeconds` 是快照的新鲜期；超过 TTL 的快照按“无人上报”处理（条目自动作废），因此 Agent 不需要额外清理逻辑。

---

## 3. 接入外部 Agent · Wiring up Orca / Claude Code / Codex

使用随仓库提供的零依赖发射器：`apps/mac-devpilot/scripts/devpilot-pet-emit.py`（纯 Python 3 标准库，可执行文件）。

### 3.1 基本用法

```bash
# 声明“我正在干活”（帧状态 = working）
apps/mac-devpilot/scripts/devpilot-pet-emit.py --agent codex --task task_1 --state working

# 等待人类拍板（needsApproval 的等价信号）
apps/mac-devpilot/scripts/devpilot-pet-emit.py --agent orca --task task_7 --state waitingOnHuman

# 干完了
apps/mac-devpilot/scripts/devpilot-pet-emit.py --agent codex --task task_1 --state succeeded

# 全部下线：写一份空快照
apps/mac-devpilot/scripts/devpilot-pet-emit.py --clear
```

参数：

| 参数 | 说明 |
| --- | --- |
| `--agent <id>` | Agent 类型，匹配 `^[a-z0-9_-]{1,24}$`（`codex` / `claude` / `orca` / `gemini` / `hermes` / 自定义） |
| `--task <id>` | 稳定任务 ID，匹配 `^[A-Za-z0-9._-]{1,48}$`；缺省等于 `--agent` |
| `--state <s>` | `idle` / `working` / `waitingOnHuman` / `succeeded` / `failed` |
| `--working/--waiting/--succeeded/--failed <n>` | 编排器（如 Orca）已知全局总量时的**聚合覆盖** |
| `--ttl <秒>` | 快照新鲜期，钳制在 `1..600`，默认 `120` |
| `--path <路径>` | 覆盖目标路径（隔离测试用）；默认是上述 Application Support 路径 |
| `--clear` | 原子写入空快照（或清掉已过期条目） |
| `--print` | 把最终 JSON 打到 stdout |

退出码：`0` 成功；`64` 参数/取值非法；`65` 因安全原因被拒绝（符号链接、非普通文件、超出字节上限等）。

### 3.2 状态映射 · How states map onto the pet

| 发射器 `--state` | 桌宠表现 |
| --- | --- |
| `working` | 打字动画 + 代码火花 |
| `waitingOnHuman` | 挥手 + 琥珀 `?` 提示牌（与“待确认”同级） |
| `succeeded` | 庆祝跳跃（可由编排器汇总后统一触发） |
| `failed` | 惊吓表情 + 珊瑚 `!` 徽章 |
| `idle` | 回到静态待机帧 |

### 3.3 编排器接入示例 · Orca / Claude Code / Codex

**Orca（多 Worker）**：编排器知道全局数量时，直接写聚合值即可：

```bash
apps/mac-devpilot/scripts/devpilot-pet-emit.py \
  --agent orca --task run_b37549413085 --state working \
  --working 3 --waiting 1
```

**Claude Code / Codex（单个会话）**：在会话开始、状态变化与结束时各调用一次：

```bash
# 会话开始
devpilot-pet-emit.py --agent codex --task "$SESSION_ID" --state working
# 需要人工确认
devpilot-pet-emit.py --agent codex --task "$SESSION_ID" --state waitingOnHuman
# 结束
devpilot-pet-emit.py --agent codex --task "$SESSION_ID" --state idle
```

> 提示：`$SESSION_ID` 请使用**稳定且无敏感信息**的标识（哈希、任务号均可）。发射器的参数文法会拒绝任何含空格、路径分隔符或超长文本的取值，从源头避免把 prompt / 路径写进状态文件。

**Hook 集成（可选）**：Claude Code 的 `Stop` / `Notification` hook、Codex 的任务结束回调都可以直接调用上述命令；发射器是**一次性进程**（毫秒级退出），不会留下常驻进程。

---

## 4. 自制与导入 `.petpack` · Authoring and importing custom packs

### 4.1 目录结构与清单

自定义包就是一个目录（解压后为 `*.petpack/`），必须且只应包含：

```
my.petpack/
├── pet.json      # 必需，schema v1
├── sprites.png   # 必需，RGBA PNG
├── preview.png   # 必需，首帧预览
└── LICENSE       # 必需，版权与许可声明
```

### 4.2 网格约定 · Grid conventions

单元格尺寸与行列数**互相独立**，因此可以接入社区开源网格：

| 单元格 | 典型用途 | 精灵表尺寸示例 |
| --- | --- | --- |
| `8×9` | 极简 8-bit 小精灵 | `4 列 × 6 行` → `32×54` |
| `8×11` | 竖版小精灵 | `4 列 × 6 行` → `32×66` |
| `16×16` | 经典 RPG 小人 | `4 列 × 8 行` → `64×128` |
| `32×32` | 高精度角色（本项目内置） | `4 列 × 8 行` → `128×256` |

仓库内提供了开源格式兼容夹具：

```
apps/mac-devpilot/Packages/DevPilotPetKit/Tests/DevPilotPetKitTests/Fixtures/compat-8x9.petpack/
```

它使用**开源别名状态键**（`idle` / `running` / `waiting` / `failed` / `success` / `sleeping`），用于验证导入器对第三方网格协议的兼容性。

### 4.3 安全边界 · Import safety rules

导入器（以及 `PetPackValidator`）必须 fail-closed：

1. **仅接受 PNG**；拒绝 SVG / GIF / WebP / 脚本 / 可执行文件。
2. **逐块剥离** `tEXt` / `iTXt` / `zTXt` / `eXIf` 等辅助块，只保留 `IHDR` / `IDAT` / `IEND`。
3. 体积上限：单图 `<= 2 MiB`、像素 `<= 512×512`、单元格 `<= 256` 个。
4. **拒绝符号链接、硬链接、`..` 路径穿越与目录外路径**；校验通过后再原子移入 `~/Library/Application Support/MacDevPilot/Pets/<id>/`（`0700`）。
5. **仅像素**：包只能替换外观，**永远不能改写气泡文案、状态语义或点击行为**。
6. 清单必须是合法 JSON、`schemaVersion = 1`、`id` 与目录名一致。

> 本仓库生成的 PNG **只含 `IHDR` / `IDAT` / `IEND`**，因此天然满足第 2 条——`apps/mac-devpilot/scripts/test_devpilot_pet_emit.py` 会对全部 5 个包做逐块断言。

### 4.4 重新生成内置包 · Regenerating the built-ins

内置像素包由**纯标准库**脚本生成（无 NumPy / Pillow 依赖）：

```bash
# 生成 4 个内置包 + 8×9 兼容夹具
python3 apps/mac-devpilot/scripts/generate-pet-packs.py

# 只校验“仓库内文件 == 生成器输出”，不写盘（适合 CI）
python3 apps/mac-devpilot/scripts/generate-pet-packs.py --check
```

脚本会创建：

- `apps/mac-devpilot/Packages/DevPilotPetKit/Sources/DevPilotPetCore/Resources/Pets/*.petpack`
- `apps/mac-devpilot/Packages/DevPilotPetKit/Tests/DevPilotPetKitTests/Fixtures/compat-8x9.petpack`

### 4.5 校验命令 · Verification

```bash
python3 -m unittest apps/mac-devpilot/scripts/test_devpilot_pet_emit.py -v
python3 -m py_compile apps/mac-devpilot/scripts/generate-pet-packs.py apps/mac-devpilot/scripts/devpilot-pet-emit.py
```

测试覆盖：发射器的状态机、聚合覆盖、`--clear`、非法参数（退出码 64）、`0700`/`0600` 权限、符号链接拒绝（退出码 65）、原子替换、字节上限；以及 5 个宠物包的清单 schema、PNG 签名、**仅 IHDR/IDAT/IEND 块**、精灵表尺寸与清单一致、每一行/每一帧都非空白。

---

## 5. English quick reference

**Packs.** Four built-in original pixel packs ship with the module (`devpilot.pip.aloha`, `devpilot.pip.hoodie`, `devpilot.pip.astro`, `devpilot.nyan.bit`) plus one open-format `8×9` compatibility fixture. Every pack is a directory with exactly `pet.json`, `sprites.png`, `preview.png` and `LICENSE`. Built-in sheets are `4 × 8` cells of `32×32` pixels (`128×256` RGBA); row index selects the state, column index the frame.

**Privacy.** Zero new TCC permissions, zero subprocesses, zero network, zero polling timers, compile-time speech templates only, and never a silent edit of `~/.claude` / `~/.codex` / `~/.hermes` (`Q-11`). The optional agent bridge writes one small read-only file — `~/Library/Application Support/MacDevPilot/AgentStatus/radar.v1.json` (`0700` dir, `0600` file, `<= 64 KiB`) — that carries only a task id, an agent kind and one of five states.

**Emitter.** `apps/mac-devpilot/scripts/devpilot-pet-emit.py` is a zero-dependency Python 3 CLI:

```bash
devpilot-pet-emit.py --agent codex --task task_1 --state working
devpilot-pet-emit.py --agent orca --task run_42 --state waitingOnHuman --working 3 --waiting 1
devpilot-pet-emit.py --clear
```

Exit codes: `0` written, `64` invalid arguments, `65` refused for safety reasons (symlinked target or parent, non-regular file, oversized payload).

**Authoring.** Custom packs use the same `pet.json` v1 schema; `sourceSize` is the *cell* size, and cell sizes may be `8×9`, `8×11`, `16×16` or `32×32`. The importer accepts PNG only, strips `tEXt`/`iTXt`/`zTXt`/`eXIf`, caps size and cell count, rejects symlinks / hardlinks / path traversal, and can never override speech or behaviour — pixels only.

**Verification.**

```bash
python3 apps/mac-devpilot/scripts/generate-pet-packs.py --check
python3 -m unittest apps/mac-devpilot/scripts/test_devpilot_pet_emit.py -v
```
