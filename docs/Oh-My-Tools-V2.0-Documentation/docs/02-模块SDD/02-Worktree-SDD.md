# Git Worktree Manager --- 详细 SDD

## 1. 组件

-   `RepositoryScanner`
-   `GitCommandAdapter`
-   `WorktreeRepository`
-   `WorktreeSafetyAnalyzer`
-   `WorktreeOperationCoordinator`
-   `WorktreePathPolicy`
-   `WorktreeEventPublisher`

## 2. Git 命令适配

所有 Git 调用经 ProcessExecutor： -
`git -C <repo> rev-parse --show-toplevel` -
`git -C <repo> worktree list --porcelain` -
`git -C <repo> status --porcelain=v2 --branch` -
`git -C <repo> worktree add <path> -b <branch> <base>` -
`git -C <repo> merge-base --is-ancestor <head> <base>`（需根据合并方向定义） -
`git -C <repo> worktree remove <path>`

不得把路径拼进 shell 字符串。所有参数独立传入。

## 3. 安全报告

``` swift
struct WorktreeSafetyReport {
    let isMainWorktree: Bool
    let hasTrackedChanges: Bool
    let hasUntrackedFiles: Bool
    let hasUnpushedCommits: Bool?
    let mergedIntoBase: Bool?
    let hasActiveAgent: Bool
    let realPath: URL
    let blockers: [SafetyBlocker]
    let warnings: [SafetyWarning]
}
```

## 4. 路径策略

-   对仓库根目录和目标目录做 standardized + resolvingSymlinks。
-   检查目标路径不能覆盖现有文件或目录。
-   禁止目标路径等于仓库根目录。
-   默认将 Worktree 放在用户指定的专用根目录。
-   不允许 `..` 穿越。
-   删除前再次解析 realpath，避免 TOCTOU 路径变化。

## 5. 并发与幂等

同一 Repository 的 Worktree add/remove 使用 repository-scoped actor
lock。操作带 operationID；重复点击返回当前操作结果，不重复执行 Git
命令。

## 6. 创建状态机

`planned -> validating -> creating -> verifying -> active | failed`

失败时检查是否产生半成品 Worktree；仅在能确认属于本次操作时清理半成品。

## 7. 删除状态机

`requested -> inspecting -> blocked | awaitingConfirmation -> removing -> verifying -> removed | failed`

默认不传 `--force`。删除 Worktree 与删除 branch 是两个独立动作。

## 8. 测试场景

-   branch already exists。
-   path already exists。
-   dirty tracked files。
-   untracked files。
-   unmerged commit。
-   detached HEAD。
-   submodule。
-   symlink path。
-   active Agent。
-   Git 命令超时。
-   两个并发操作。
-   删除主 Worktree。
-   删除后验证 `git worktree list` 不再包含目标。
