# Trellis 规划校验记录

此文件保留规划阶段的历史快照；后续 review and start 的执行结果见 apps/mac-devpilot/docs/ACCEPTANCE.md，任务当前状态以 Trellis 为准。

日期：2026-11-09。结论：**规划结构校验及独立内容复核 PASS**。产品状态仍为 planning / NOT_RUN，产品验收为 BLOCKED。

## 已执行检查

- Trellis 0.6.17：父任务及 11 个子任务逐项运行 `python3 .trellis/scripts/task.py validate <task-dir>`，12 次退出码均为 0，无警告。
- 12 个任务均保持 planning；父子关系双向一致；每项都有 prd/design/implement、非空 implement/check JSONL。
- DAG 无环，task.json 的依赖元数据与 dag.json 一致；33 个切片完整。
- F-001～F-014 均有分期归属；18 个原始 T 用例、20 个补充 X 用例、G-01～G-12 均有追溯。
- JSONL 指向的文件存在且未超过 32768-byte 单文件上限；原始 PRD 已逐字分为 3 份带 SHA-256 的研究引用，避免末尾门禁被截断。
- 规划文档本地链接可解析；`git diff --check` 退出码为 0。
- 四份输入文档与既有源代码未被本规划修改。快照中发现 pnpm-workspace.yaml 在会话期间发生其他变动，本规划没有写入或回滚该文件；未将整棵工作树宣称为字节不变。

每项 native validate 的实际参数和退出码见 [机器可读记录](plan-validation.json)。静态检查使用 Python 标准库读取 JSON、做 DFS 检测环、校验文件/链接/原始用例集合与本轮读取时的 SHA-256 快照。

## 独立内容复核

分析代理先审查需求与原始 DAG，再独立审查落盘结果。发现并修正：配置导出/迁移缺口、启动请求重放、Open Web 归属、所有权必要/辅助证据、早期任务与全量 Gate 混淆，以及系统保护进程的可测分类。
修订后二次复核通过，无剩余内容性阻断。此复核只证明规划可以交接，不证明未来代码安全或可运行。

## 可重复的结构检查

在仓库根运行以下只读校验；不会 start/archive 任务，也不会执行真实服务命令：

```sh
python3 - <<'CHECK'
from pathlib import Path
import json, subprocess
plan = json.loads(Path('docs/mac-devpilot/planning/dag.json').read_text())
graph = {task['id']: task['depends_on'] for task in plan['tasks']}
seen, active = set(), set()
def visit(node):
    assert node in graph and node not in active
    if node in seen:
        return
    active.add(node)
    for dependency in graph[node]:
        visit(dependency)
    active.remove(node)
    seen.add(node)
for node in graph:
    visit(node)
paths = [plan['parent_task']] + [task['task_dir'] for task in plan['tasks']]
for path in paths:
    subprocess.run(['python3', '.trellis/scripts/task.py', 'validate', path], check=True)
assert len(graph) == 11
assert sum(len(task['slices']) for task in plan['tasks']) == 33
print('PASS: DAG and Trellis context structure')
CHECK
```

## 尚未执行

WP0 环境/服务基线、Swift/Xcode 构建、单元/集成/UI/性能测试、真实 Colima/dsh 生命周期、Stitch 画板生成、签名公证和发布均未执行。不把本报告的 PASS 用于任何产品 Gate。
