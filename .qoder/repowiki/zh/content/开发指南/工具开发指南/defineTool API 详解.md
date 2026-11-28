# defineTool API 详解

<cite>
**本文引用的文件**   
- [apps/web/src/tools/tool.ts](file://apps/web/src/tools/tool.ts)
- [apps/web/src/tools/tools.types.ts](file://apps/web/src/tools/tools.types.ts)
- [apps/web/src/tools/index.ts](file://apps/web/src/tools/index.ts)
- [apps/web/src/tools/registry/tool-definition.ts](file://apps/web/src/tools/registry/tool-definition.ts)
- [apps/web/src/tools/uuid-generator/index.ts](file://apps/web/src/tools/uuid-generator/index.ts)
- [apps/web/src/tools/json-viewer/index.ts](file://apps/web/src/tools/json-viewer/index.ts)
- [apps/web/src/tools/html-wysiwyg-editor/index.ts](file://apps/web/src/tools/html-wysiwyg-editor/index.ts)
</cite>

## 目录
1. [简介](#简介)
2. [项目结构中的工具注册位置](#项目结构中的工具注册位置)
3. [核心类型定义](#核心类型定义)
4. [defineTool 函数行为](#definetool-函数行为)
5. [Tool 接口字段说明](#tool-接口字段说明)
6. [工具分类系统](#工具分类系统)
7. [完整使用示例与最佳实践](#完整使用示例与最佳实践)
8. [国际化注意事项](#国际化注意事项)
9. [性能优化建议](#性能优化建议)
10. [常见错误与排错](#常见错误与排错)
11. [总结](#总结)

## 简介
`defineTool` 是 Oh My Tools Web 前端中用于声明一个“工具”的工厂函数。开发者在每个工具模块中调用它，导出一个包含路由、组件、图标、描述、关键词等元信息的对象；应用启动时再通过统一的工具索引把各个工具汇总到分类列表中，供侧边栏、搜索面板和页面路由使用。

该文档聚焦以下目标：
- 解释 `defineTool` 的参数类型、必填字段和可选字段。
- 详细说明 `Tool` 接口的所有属性，包括 `name`、`path`、`description`、`keywords`、`component`、`icon`、`redirectFrom`、`isNew`、`createdAt`。
- 说明 `isNew` 的自动计算逻辑以及 `createdAt` 的作用。
- 给出 TypeScript 类型定义和使用示例，涵盖基本用法、高级配置和最佳实践。
- 说明工具分类系统的工作原理和 `category` 字段的来源。
- 补充国际化支持和性能优化建议。

## 项目结构中的工具注册位置
每个工具通常位于 `apps/web/src/tools/<工具名>/index.ts`，并通过 `defineTool` 导出 `tool` 常量。例如：
- UUID 生成器：`apps/web/src/tools/uuid-generator/index.ts`
- JSON 查看器：`apps/web/src/tools/json-viewer/index.ts`
- HTML 富文本编辑器：`apps/web/src/tools/html-wysiwyg-editor/index.ts`

这些工具在 `apps/web/src/tools/index.ts` 中被统一导入，并按业务领域组织为分类数组，最终再展开成扁平的工具列表。

```mermaid
graph TB
    ToolModule["单个工具的 index.ts<br/>调用 defineTool 导出 tool"] --> RegistryIndex["tools/index.ts<br/>统一导入并分组"]
    RegistryIndex --> CategoryList["按分类组织工具"]
    RegistryIndex --> FlatTools["扁平化工具列表"]
    FlatTools --> AppUI["应用界面、搜索、路由等消费方"]
```

**图表来源**
- [apps/web/src/tools/uuid-generator/index.ts:1-12](file://apps/web/src/tools/uuid-generator/index.ts#L1-L12)
- [apps/web/src/tools/json-viewer/index.ts:1-13](file://apps/web/src/tools/json-viewer/index.ts#L1-L13)
- [apps/web/src/tools/html-wysiwyg-editor/index.ts:1-12](file://apps/web/src/tools/html-wysiwyg-editor/index.ts#L1-L12)
- [apps/web/src/tools/index.ts:1-202](file://apps/web/src/tools/index.ts#L1-L202)

**章节来源**
- [apps/web/src/tools/uuid-generator/index.ts:1-12](file://apps/web/src/tools/uuid-generator/index.ts#L1-L12)
- [apps/web/src/tools/json-viewer/index.ts:1-13](file://apps/web/src/tools/json-viewer/index.ts#L1-L13)
- [apps/web/src/tools/html-wysiwyg-editor/index.ts:1-12](file://apps/web/src/tools/html-wysiwyg-editor/index.ts#L1-L12)
- [apps/web/src/tools/index.ts:1-202](file://apps/web/src/tools/index.ts#L1-L202)

## 核心类型定义
`Tool` 接口定义在 `apps/web/src/tools/tools.types.ts`，是 `defineTool` 输入的基础契约。同时还有两个辅助类型：
- `ToolCategory`：表示一个分类及其包含的工具数组。
- `ToolWithCategory`：为 `Tool` 增加 `category` 字段，用于展示层或搜索层知道工具所属分类。

此外，`apps/web/src/tools/registry/tool-definition.ts` 还定义了面向第二阶段扩展的 `ToolDefinition` 类型，包含运行时、权限、快捷面板支持等更丰富的元数据，但与当前 `defineTool` 返回的 `Tool` 不是同一结构。

```mermaid
classDiagram
    class Tool {
        +string name
        +string path
        +string description
        +string[] keywords
        +() => Promise<Component> component
        +Component icon
        +string[] redirectFrom
        +boolean isNew
        +Date createdAt
    }

    class ToolCategory {
        +string name
        +Tool[] components
    }

    class ToolWithCategory {
        +string category
    }

    Tool <|-- ToolWithCategory : "扩展"
    ToolCategory --> Tool : "包含多个"
```

**图表来源**
- [apps/web/src/tools/tools.types.ts:1-20](file://apps/web/src/tools/tools.types.ts#L1-L20)

**章节来源**
- [apps/web/src/tools/tools.types.ts:1-20](file://apps/web/src/tools/tools.types.ts#L1-L20)
- [apps/web/src/tools/registry/tool-definition.ts:1-59](file://apps/web/src/tools/registry/tool-definition.ts#L1-L59)

## defineTool 函数行为
`defineTool` 接收一个参数，类型是 `WithOptional<Tool, 'isNew'>`。这个包装类型的含义是：
- 输入对象必须满足 `Tool` 接口的所有必填字段。
- `isNew` 字段被标记为可选，因为它的值由 `defineTool` 根据 `createdAt` 自动计算。

函数主要做两件事：
1. 如果提供了 `createdAt`，则判断该时间是否晚于“两周前”。如果是，则 `isNew` 为真；否则为假。
2. 返回一个新对象，其中先放置计算出的 `isNew`，再合并原始工具对象。这样即使传入对象也包含 `isNew`，也会被返回值中的 `isNew` 覆盖。

```mermaid
flowchart TD
    Start["调用 defineTool(tool)"] --> CheckCreated["是否存在 createdAt?"]
    CheckCreated -->|否| SetNewFalse["isNew = false"]
    CheckCreated -->|是| CompareTime["比较 createdAt 与两周前的时间"]
    CompareTime --> IsAfter{"createdAt 是否在两周之后?"}
    IsAfter -->|是| SetNewTrue["isNew = true"]
    IsAfter -->|否| SetNewFalse
    SetNewTrue --> BuildResult["构建返回对象"]
    SetNewFalse --> BuildResult
    BuildResult --> End["返回 { isNew, ...tool }"]
```

**图表来源**
- [apps/web/src/tools/tool.ts:1-13](file://apps/web/src/tools/tool.ts#L1-L13)

**章节来源**
- [apps/web/src/tools/tool.ts:1-13](file://apps/web/src/tools/tool.ts#L1-L13)

## Tool 接口字段说明

### 必填字段

| 字段 | 类型 | 是否必填 | 说明 |
|---|---|---:|---|
| `name` | `string` | 是 | 工具名称。推荐通过国际化翻译函数获取，以适配多语言界面。 |
| `path` | `string` | 是 | 工具的路由路径。通常是以 `/` 开头的绝对路径，例如 `/uuid-generator`。 |
| `description` | `string` | 是 | 工具的描述文本。同样建议使用国际化键值，便于本地化显示。 |
| `keywords` | `string[]` | 是 | 用于搜索匹配的关键词数组。应包含用户可能输入的中文、英文和相关同义词。 |
| `component` | `() => Promise<Component>` | 是 | 懒加载组件函数。返回一个 Vue 组件的异步加载结果，避免一次性加载所有工具 UI。 |
| `icon` | `Component` | 是 | 工具图标组件。项目中常用 `@vicons/tabler` 中的图标组件。 |

### 可选字段

| 字段 | 类型 | 是否必填 | 说明 |
|---|---|---:|---|
| `redirectFrom` | `string[]` | 否 | 旧路由重定向数组。访问这些旧路径时会被重定向到当前工具的 `path`。 |
| `createdAt` | `Date` | 否 | 工具创建时间。不传时 `isNew` 为假；传入后由 `defineTool` 自动计算 `isNew`。 |
| `isNew` | `boolean` | 否（但会被覆盖） | 表示是否为新工具。虽然在 `Tool` 接口中作为属性存在，但在 `defineTool` 输入中是可选的，且返回值会强制覆盖该字段。 |

需要注意：
- `isNew` 不应由开发者手动设置。如果你传入 `createdAt`，系统会自动决定它是否为新工具。
- `createdAt` 是一个 `Date` 对象。若值为未来时间或非常接近当前时间，`isNew` 会保持为真；若早于两周前，则为假。
- `redirectFrom` 适合工具改名、路由迁移时使用，避免旧链接失效。

**章节来源**
- [apps/web/src/tools/tools.types.ts:1-20](file://apps/web/src/tools/tools.types.ts#L1-L20)
- [apps/web/src/tools/tool.ts:1-13](file://apps/web/src/tools/tool.ts#L1-L13)

## 工具分类系统
工具分类并不是由每个 `Tool` 对象直接携带的，而是在 `apps/web/src/tools/index.ts` 中集中维护。流程如下：

1. 每个工具模块导出一个 `tool` 对象。
2. `tools/index.ts` 导入所有工具，并按业务主题组织成 `ToolCategory[]`。
3. `toolsByCategory` 保留分类结构。
4. `tools` 通过扁平化所有分类下的工具，得到无分类信息的工具数组。
5. `toolsWithCategory` 再次遍历分类，给每个工具附加 `category` 字段，形成 `ToolWithCategory`。

```mermaid
sequenceDiagram
    participant Module as "工具模块"
    participant Index as "tools/index.ts"
    participant Categories as "分类数组"
    participant Flat as "扁平工具列表"
    participant WithCat as "带分类工具列表"

    Module->>Index: 导出 tool 对象
    Index->>Categories: 将工具放入分类
    Index->>Flat: 展开所有分类的工具
    Index->>WithCat: 为每个工具添加 category 字段
```

**图表来源**
- [apps/web/src/tools/index.ts:1-202](file://apps/web/src/tools/index.ts#L1-L202)

当前仓库中已经预定义了一些分类，例如：
- Crypto
- Converter
- Web
- Images and videos
- Development
- Network
- Math
- Measurement
- Text
- Data

当你新增工具时，需要把它添加到对应分类的 `components` 数组中，而不是在工具自身的 `Tool` 对象里写 `category`。

**章节来源**
- [apps/web/src/tools/index.ts:1-202](file://apps/web/src/tools/index.ts#L1-L202)

## 完整使用示例与最佳实践

### 基本用法
最简工具只需要提供名称、路径、描述、关键词、组件和图标。UUID 生成器就是一个典型例子：它没有 `redirectFrom`，也没有 `createdAt`，因此 `isNew` 由 `defineTool` 自动设为假。

参考路径：
- [apps/web/src/tools/uuid-generator/index.ts:1-12](file://apps/web/src/tools/uuid-generator/index.ts#L1-L12)

### 高级配置选项

#### 重定向旧路径
当工具路由发生变化时，可通过 `redirectFrom` 保留旧链接。JSON 查看器的示例展示了从旧路径 `/json-viewer` 重定向到新工具。

参考路径：
- [apps/web/src/tools/json-viewer/index.ts:1-13](file://apps/web/src/tools/json-viewer/index.ts#L1-L13)

#### 设置新工具标记
如果你希望工具上线初期显示“新工具”标识，可以在 `createdAt` 中设置一个近期时间。例如设置为当前日期或过去两周内，`isNew` 就会变为真。超过两周后，`isNew` 会自动变为假。

注意：不要手动设置 `isNew`；请只设置 `createdAt`。

#### 分类归属
不要把 `category` 写在工具本身的 `defineTool` 配置中。应该把工具导入 `tools/index.ts`，并放入某个分类的 `components` 数组。

参考路径：
- [apps/web/src/tools/index.ts:1-202](file://apps/web/src/tools/index.ts#L1-L202)

### 最佳实践
- **名称和描述使用国际化键**：通过 `translate` 获取，保证不同语言下显示一致。
- **关键词要贴近用户搜索习惯**：既包含英文技术词，也包含中文常用词。
- **组件使用懒加载**：`component` 必须是返回 Promise 的函数，避免一次性加载所有工具页面。
- **图标使用稳定组件**：优先使用项目内已有的图标库组件，保持风格一致。
- **路由命名保持一致性**：`path` 应与工具模块名、文件名和业务语义对齐。
- **迁移旧路由时使用 `redirectFrom`**：减少外部链接和用户书签失效。
- **新工具生命周期管理**：用 `createdAt` 控制“新工具”标签，避免长期显示误导用户。

**章节来源**
- [apps/web/src/tools/uuid-generator/index.ts:1-12](file://apps/web/src/tools/uuid-generator/index.ts#L1-L12)
- [apps/web/src/tools/json-viewer/index.ts:1-13](file://apps/web/src/tools/json-viewer/index.ts#L1-L13)
- [apps/web/src/tools/html-wysiwyg-editor/index.ts:1-12](file://apps/web/src/tools/html-wysiwyg-editor/index.ts#L1-L12)
- [apps/web/src/tools/index.ts:1-202](file://apps/web/src/tools/index.ts#L1-L202)

## 国际化注意事项
项目中工具的名称和描述通常通过 `translate` 函数从国际化资源中读取。这带来几个重要约定：

1. **不要在工具定义中硬编码自然语言文案**。应使用可翻译键，例如 `tools.uuid-generator.title` 和 `tools.uuid-generator.description`。
2. **关键词可以包含多语言词汇**。例如 UUID 工具的关键词同时包含英文 `uuid`、`unique`、`identifier` 等，便于不同语言用户使用。
3. **国际化键变更时要同步更新所有引用处**。修改键名后，不仅要在工具定义中更新，还要检查是否还有其他代码依赖相同键。
4. **新增语言时需要补充对应翻译**。否则可能出现未翻译键或空文案。
5. **不要在 `translate` 调用中执行昂贵计算**。工具定义会在应用启动阶段求值，应尽量保持轻量。

**章节来源**
- [apps/web/src/tools/uuid-generator/index.ts:1-12](file://apps/web/src/tools/uuid-generator/index.ts#L1-L12)
- [apps/web/src/tools/json-viewer/index.ts:1-13](file://apps/web/src/tools/json-viewer/index.ts#L1-L13)
- [apps/web/src/tools/html-wysiwyg-editor/index.ts:1-12](file://apps/web/src/tools/html-wysiwyg-editor/index.ts#L1-L12)

## 性能优化建议
`defineTool` 本身很轻，但工具数量较多时仍会影响启动性能和内存占用。以下是关键优化点：

| 优化项 | 原因 | 建议 |
|---|---|---|
| 懒加载组件 | `component` 是懒加载函数，能延迟加载具体工具页面 | 确保组件路径正确，不要引入重型副作用 |
| 避免在工具定义中执行副作用 | 工具定义会在应用启动时被导入和求值 | 初始化逻辑放在组件内部或路由守卫中 |
| 控制关键词数量 | 搜索索引可能基于关键词匹配 | 只保留必要、高频、准确的关键词 |
| 合理划分分类 | 分类用于界面组织和过滤 | 分类不宜过细或过粗，保持业务语义清晰 |
| 谨慎使用 `createdAt` | 每次应用启动都会计算 `isNew` | 只在确实需要“新工具”标识时设置 |
| 避免重复导入 | `tools/index.ts` 会导入大量工具 | 保持模块结构清晰，避免循环依赖 |
| 与第二阶段工具定义区分 | `ToolDefinition` 是更完整的运行时契约 | 不要混淆 `Tool` 和 `ToolDefinition` |

**章节来源**
- [apps/web/src/tools/tool.ts:1-13](file://apps/web/src/tools/tool.ts#L1-L13)
- [apps/web/src/tools/tools.types.ts:1-20](file://apps/web/src/tools/tools.types.ts#L1-L20)
- [apps/web/src/tools/registry/tool-definition.ts:1-59](file://apps/web/src/tools/registry/tool-definition.ts#L1-L59)
- [apps/web/src/tools/index.ts:1-202](file://apps/web/src/tools/index.ts#L1-L202)

## 常见错误与排错

### 忘记提供必填字段
如果缺少 `name`、`path`、`description`、`keywords`、`component` 或 `icon`，TypeScript 编译阶段通常会报错。请对照 `Tool` 接口补全字段。

参考路径：
- [apps/web/src/tools/tools.types.ts:1-20](file://apps/web/src/tools/tools.types.ts#L1-L20)

### 手动设置 `isNew`
`isNew` 应由 `defineTool` 自动计算。如果你传入 `createdAt`，系统会根据时间判断；如果传入 `isNew`，返回值中的 `isNew` 仍会覆盖你的值。

参考路径：
- [apps/web/src/tools/tool.ts:1-13](file://apps/web/src/tools/tool.ts#L1-L13)

### 工具没有出现在分类列表中
如果工具导出了但没有出现在界面中，检查：
- 是否已在 `tools/index.ts` 中导入该工具。
- 是否已将其加入某个分类的 `components` 数组。
- 分类名称是否与预期一致。

参考路径：
- [apps/web/src/tools/index.ts:1-202](file://apps/web/src/tools/index.ts#L1-L202)

### 路由无法访问
检查：
- `path` 是否以 `/` 开头。
- 是否有对应的路由注册。
- 是否使用了 `redirectFrom` 但忘记配置重定向。

参考路径：
- [apps/web/src/tools/json-viewer/index.ts:1-13](file://apps/web/src/tools/json-viewer/index.ts#L1-L13)

### “新工具”标识一直不消失
如果设置了 `createdAt`，超过两周后 `isNew` 会自动变为假。如果仍然显示为新工具，检查：
- `createdAt` 是否是有效的 `Date`。
- 时间是否真的早于两周前。
- 是否误以为需要手动关闭 `isNew`。

参考路径：
- [apps/web/src/tools/tool.ts:1-13](file://apps/web/src/tools/tool.ts#L1-L13)

**章节来源**
- [apps/web/src/tools/tool.ts:1-13](file://apps/web/src/tools/tool.ts#L1-L13)
- [apps/web/src/tools/json-viewer/index.ts:1-13](file://apps/web/src/tools/json-viewer/index.ts#L1-L13)
- [apps/web/src/tools/index.ts:1-202](file://apps/web/src/tools/index.ts#L1-L202)

## 总结
`defineTool` 是一个简洁而稳定的工具声明入口。它将工具元数据与运行时细节解耦，让每个工具模块只需关注自己的名称、路径、描述、关键词、组件和图标。`isNew` 的自动计算机制简化了新工具的生命周期展示，`redirectFrom` 支持路由迁移，分类系统则在应用层面统一管理工具的组织方式。

在实际开发中，建议遵循以下原则：
- 使用 `Tool` 接口定义的必填字段完成基础工具声明。
- 通过 `createdAt` 控制新工具标识，而不是手动设置 `isNew`。
- 通过 `redirectFrom` 处理历史路由。
- 把工具加入 `tools/index.ts` 的分类中，而不是在工具自身对象中写 `category`。
- 使用国际化键管理名称和描述。
- 保持组件懒加载，避免影响启动性能。