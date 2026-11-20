# Git Worktree Manager --- PRD + SDD

## 1. 目标

为并行 Agent 和多任务开发提供隔离工作目录。每个任务优先使用独立
Worktree，避免多个 Agent 修改同一 checkout。

## 2. 功能

P0：发现 Repository；列出 Worktree、分支和 HEAD；创建 Worktree +
新分支；打开 Finder/IDE/Terminal；显示 dirty/untracked；判断相对指定
base branch 是否已合并；安全删除。

P1：关联 Agent Session、Diff 摘要、Worktree
模板、端口分配提示、清理候选列表。

不做：替代 Git GUI、自动解决冲突、自动合并/推送、未经确认删除分支。

## 3. 创建流程

1.  选择 Repository。
2.  输入 Worktree 名称和 Branch。
3.  选择 base branch/commit。
4.  选择目标路径。
5.  预检分支、路径和仓库状态。
6.  展示执行计划。
7.  参数数组执行 `git worktree add`。
8.  再读取 `git worktree list --porcelain` 验证。
9.  建立记录并发布事件。

## 4. 删除流程

检查是否主工作目录、是否 dirty、是否有 untracked、是否有未合并
commit、是否有活跃 Agent/进程、realpath 是否在允许目录。

默认只允许安全删除。存在未提交变更时阻断默认删除；用户显式选择备份/保留后才可继续。`--force`
不作为普通按钮。

## 5. 接口

``` swift
protocol GitRepositoryAdapter {
    func inspectRepository(at path: URL) async throws -> RepositorySnapshot
    func listWorktrees(repository: RepositoryID) async throws -> [WorktreeSnapshot]
    func createWorktree(_ request: CreateWorktreeRequest) async throws -> WorktreeSnapshot
    func inspectWorktree(path: URL) async throws -> WorktreeSafetyReport
    func removeWorktree(_ request: RemoveWorktreeRequest) async throws
}
```

## 6. 异常

branchAlreadyExists、pathAlreadyExists、repositoryNotFound、detachedHead、dirtyWorktree、untrackedFiles、unmergedCommits、worktreeBusy、gitVersionUnsupported。

## 7. 验收

-   创建后 Git 自身能识别 Worktree。
-   并行创建不同分支不会覆盖。
-   删除 dirty Worktree 被阻断。
-   删除主工作目录被阻断。
-   符号链接路径逃逸被阻断。
-   删除 Worktree 不自动删除 branch。
-   Agent 结束后保留 Worktree，除非用户明确清理。
