# 根因证据

只读curl，--noproxy '*' --max-time5 --output /dev/null，不跟随重定向、不记录响应头/正文：HEAD http://127.0.0.1:3080/ →401，GET同址→401，均exit0，响应约3–6ms。不能以页面能打开推定匿名请求200；也不需要读取浏览器会话。

LocalServiceCatalogRuntime.legacyObservation()将session/port存在且HTTP非200–399映射为unhealthy，同时message为空且丢失httpStatus；ServiceMenuView仅映射unhealthy→健康检查异常。原maintenance spec已要求401/403单独说明。通用ManagedTmuxController也在确认identity/listener后丢弃HTTP结果。

修复展示不放宽健康标准或生命周期授权。用户“信任配置”提示是Start授权条件，不是HTTP401成因。
