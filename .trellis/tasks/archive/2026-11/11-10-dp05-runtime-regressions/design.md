# 修复设计

DispatchIO read EOF 后请求关闭通道，只有 cleanup 回调已 close duplicated FD 才通知上层流完成。超时返回继续依照原有 cleanupPending/outputIncomplete 合同。

Foundation 的 URL.path 对 `%00` 可能保持编码；本地绝对文件 URL 校验增加编码 NUL 拒绝，保留 `%2500` 的正常文件名语义。复用现有 PathResolver 边界，不新增依赖或并行实现。
