# Design

- 使用既有独立 release workflow、build-app.sh、package-release.py与AppKit正常退出/启动。版本元数据与发布文案是唯一产品配置改动。
- main整合通过安全fast-forward/merge，禁止force push；发布tag指向已提交并在main中的准确快照。
- 优先使用GitHub生成并校验的DMG安装；如CI因配额不可用，使用干净准确tag本地构建的同一发布DMG，记录fallback来源。
- 运行App与生产数据保持独立：snapshot存ignored build路径0700，私有文件0600；只发布显式allowlist。先完成构建验证再重启安装App。
- 发布不可覆盖；回退使用保留旧bundle和原数据，若任何安装校验失败则恢复旧App，不删除现场证据。
