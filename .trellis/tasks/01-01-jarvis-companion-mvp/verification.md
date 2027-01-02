# 赛博伴侣 MVP 本地验收记录

2027-01-01，基线 `e01145b2568a6431f547f7f19b9d7f3f87eab2d7`。工作树 `bingooyong/taimen`，Apple Silicon、macOS 27.3.1、Swift 6.4.4。以下命令从仓库根执行。设计裁决见 [PRD §9](../../../docs/mac-devpilot/design/jarvis-cyber-companion/PRD.md)。

## 交付与结果

| 范围 | 本轮结果 |
| --- | --- |
| 规划 | 重算 77 项，12 高、55 中、10 低。20 个非空映射涉及 17 个蓝方编号，纠正历史台账的 16。九份冻结文件和原审阅报告字节不变。七份当前文档 SHA-256 匹配台账。 |
| MVP-01 | 会话、风险、Cron、急停代次。覆盖跨时区与夏令时、重启去重、静默和错过执行。 |
| MVP-02、03 | 两区离线 HTTP 编码、4 个 Jev 槽及第 5 个溢出、独立聊天流、七包 DTO、隐私与取消、降级、超时和熔断。仅明确可发送的用户输入有云端通道。宿主仅接入可选的意图分类。 |
| MVP-04、05 | SQLite、FTS5、遗忘、三套人设、六份文档和实际 16 KiB 封包。1000 行、100 次查询，专项 p95 为 2.923 ms，全包串行 p95 为 3.785 ms，后者最大值为 5.741 ms。未承诺物理介质擦除。 |
| MVP-06 | 光团、像素桌宠活动桥、极简模式、默认关闭的字幕。隐藏时 0 动画计数，空闲 10.5 秒后无活动动画定时器。PetKit 和 Runner 源码未改动。 |
| MVP-07 | 四主题、四分区、96 张页面与 80 张徽标截图，涵盖 600pt 内容区及 720/760/1159/1160/1161pt 窗口。3293 项原生、9 项静态检查通过，264 项对比度检查中正文与徽标最低 4.74∶1。修正窄宽说明换行，调深共享 daylight 警告色和危险色。 |
| MVP-08 | 八项现有回归退出码均为 0。宿主 60 项检查通过。默认无伴侣任务、快捷键、窗口、模型租约和存储初始化。另扫描 12 份伴侣源文件中的七类禁用 API。模拟急停同步段 1.170 ms，后台清理观测 7.307 ms。 |

## 复验命令

以下检查退出码均为 0。Core 串行模式沿用 `apps/mac-devpilot/scripts/verify.sh unit` 的 `--no-parallel`，并显式启用完整并发检查。专项 49 项包含在全包 922 项 Swift Testing 中，另有 19 项 XCTest。PetKit 为 18 项。

```sh
python3 docs/mac-devpilot/design/jarvis-cyber-companion/audit-glm-gpt/verify-audit.py
swift test --package-path apps/mac-devpilot/Packages/DevPilotCore -Xswiftc -strict-concurrency=complete -Xswiftc -warnings-as-errors --filter Companion
swift test --package-path apps/mac-devpilot/Packages/DevPilotCore -Xswiftc -strict-concurrency=complete -Xswiftc -warnings-as-errors --no-parallel
swift test --package-path apps/mac-devpilot/Packages/DevPilotPetKit -Xswiftc -strict-concurrency=complete -Xswiftc -warnings-as-errors
python3 apps/mac-devpilot/scripts/verify-companion-runtime.py
python3 apps/mac-devpilot/scripts/verify-companion-ui.py
out="$(mktemp -d)"
for name in ports-ui settings-window smart-break alfred-assistant window-layout local-llm pet-companion
do
  python3 "apps/mac-devpilot/scripts/verify-$name.py" --output-dir "$out/$name" || exit 1
done
python3 apps/mac-devpilot/scripts/verify-clipboard-sampler.py
env PNPM_CONFIG_STORE_DIR="$HOME/.local/share/pnpm/store" npm_config_store_dir="$HOME/.local/share/pnpm/store" apps/mac-devpilot/scripts/build-app.sh --configuration Debug --local
app=apps/mac-devpilot/build/MacDevPilot.app
codesign --verify --deep --strict "$app"
python3 apps/mac-devpilot/scripts/smoke.py --bundle-only "$app"
lipo -archs "$app/Contents/MacOS/MacDevPilot"
lipo -archs "$app/Contents/Helpers/DevPilotRunner"
git diff --check
```

应用和 Runner 均含 arm64 与 x86_64。此轮 Debug 本地临时签名成品的 SHA-256 如下。

| 二进制 | SHA-256 |
| --- | --- |
| MacDevPilot | `cf334e94b99a97cea5ab6000fe140074622d3a94b7c1e32932f857e55a7a533a` |
| DevPilotRunner | `8baf5d838606eeb847e3ea057b6fef605445cd335851294d84ff2376f614007c` |

## 失败记录和边界

- 全包去掉 `--no-parallel` 两次退出 1，分别为 65、67 个问题。追加 `--parallel --num-workers 4` 仍退出 1，有 64 个问题。涉及伴侣的限时决策，以及进程执行、服务生命周期和文件搜索等测试。并发运行下的计时问题仍在，未放宽生产截止时间或跳过套件。
- 最初取消压力检查有 3/12 次出现晚发，加入取消处理与发送前复核后 12/12 通过。宿主检查另发现恢复后旧命令仍可执行、未来日程版本影响人设加载、急停键隐式带 Shift。修正并复验后默认组合为 `⌃⌥⌘.`。
- UI 使用临时 SwiftUI 探针和进程内事件，已抽查 720pt 记忆页。宿主使用模拟 Carbon、临时存储和合成输入。未验证实体按键、VoiceOver、实际动画能耗、安装版、真实模型与 Jev 网络、Intel 实机、macOS 14 实机或发布签名。没有连接器、语音、3D 或自动执行器上线。

## 并行故障与伴侣交互复验（2027-01-02 本机日期）

本节记录后续版本，保留上节的初次失败。源码基线仍为 `e01145b2568a6431f547f7f19b9d7f3f87eab2d7`，包含未提交修改。本机证据位于 `apps/mac-devpilot/build/evidence/core-parallel-2Z2OKx/`。

- 普通、短时限和性能测试由三个 Swift Build 测试目标分开运行，限制共享夹具的套件内争用。管道描述符计数改在独立 XCTest 进程中验证。端口终止用例保留两个端点断言。生产超时未放宽。默认、并行、四 worker 并行、串行均退出 0。
- 同目录新增文件会改变目录的大小和修改时间。父目录核对改为设备、inode、属主、权限和类型，叶文件及操作目标保留严格快照。剪贴板和伴侣存储在关闭目录描述符前显式解锁。复现测试覆盖同级文件并发变化、权限撤销，以及另一个描述符仍然持有锁的情况。
- `DEVPILOT_ALFRED_FIXTURE_DIR` 指向三个合成夹具，`DEVPILOT_FILE_SEARCH_BENCHMARK=1` 开启十万文件基准，`DEVPILOT_BENCHMARK_REVISION` 取当前 HEAD。直接执行四 worker 并行命令以及 `apps/mac-devpilot/scripts/verify.sh unit-parallel` 均退出 0。20 项 XCTest、187 项时限、17 项性能及 719 项普通用例，共 943 项，零失败、零跳过。基准只覆盖开发机局部指标。
- `python3 apps/mac-devpilot/scripts/verify-companion-ui.py` 退出 0，3369 项原生、9 项静态检查，96 张页面截图。包含 128 次四主题、两种宽度、四个标签、四个方向的留白点击。整块命中规则写入 `.trellis/spec/mac-devpilot/native/ui-design-system.md`。使用进程内事件和隔离的 SwiftUI 宿主。
- `python3 apps/mac-devpilot/scripts/verify-companion-runtime.py` 退出 0，83 项断言，覆盖单击、轻微移动、拖动、点击穿透、切换星璃外观、语音打断和会议清理。临时存储，音频与热键使用替身。
- `python3 apps/mac-devpilot/scripts/verify-companion-voice.py --synthesize` 退出 0，80 项合成断言，通过本机 Tingting 音色写入内存 106321 个 24 kHz 采样，未启动麦克风和扬声器。尚未验证真实授权、声学回声消除、打断延迟或真实模型回复。
- SceneKit 两种外观、四个尺寸、三种姿态的 24 张实际渲染均含透明通道且状态可区分。自然比例与卡通模型均为程序化建模。未获得照片级人物素材。外部 VRM 仍不可用。

### 本机 Release 候选

通用 Release 构建、包检查、严格签名检查、打包和清单复核均退出 0。构建前后 210 个输入文件 SHA-256 一致。版本 0.1.9 (10)，本地临时签名，未公证。主程序与 Runner 均有 arm64 和 x86_64。证据见 `locked/release-provenance.json`、`sources.sha256`、`releaseLocked.log` 和 `validated2.log`。

| 文件 | SHA-256 |
| --- | --- |
| MacDevPilot | `bac313eda0c4a2cbee12bf7b9ddda66971f8b3597d0825dd645585cfd49e76e5` |
| DevPilotRunner | `b2631d9636357db04e6e936ab38629af3e29fa13846b2fdc9ad6b541319fa24e` |
| DMG | `82cc36fe9bc8786c8dfdcc064632fdace4c8ddc2d38b05fb724216e5479bdabc` |

安装预检发现从工作树 build 目录启动的同标识实例，依照合同 §10.4 暂停替换。此时尚未验证安装版和实际剪贴板采样。

### 3D 冻结复核

`CompanionMaidView.swift` 的 SHA-256 为 `27385dc8eeb398323c12af05271e2d243886a71c21197dc820bf8838b8013a2e`，与 Release 构建清单、仓库源码、独立编译副本一致。复核全部 210 项输入与 22 份图像，均与对应清单一致。证据保存在本机验证目录的 `maid-frozen/`。旧版卡通对照的 9 张图各有 82 至 190 个像素差异，最大单通道差为 14/255。默认构造器与显式 natural 渲染也存在差异，未判定像素完全一致。

220pt 自然比例模型的独立优化编译探针连续渲染 30 帧，平均 5.80 ms。另以 30 fps 为目标，预热 30 帧后测量 900 帧交替说话与工作姿态，耗时中位数 17.59 ms、p95 27.45 ms、最高 49.17 ms。四次进程峰值 RSS 均为 53608448 字节。恢复静止后连续 300 次调用复用同一帧，探针退出 0，见 `sustained.log`。本次短时渲染不覆盖整机能耗、语音同步延迟及长时间稳定性。

### 写真与正式安装复验（2027-01-02 本机日期）

用户授权通过原提供方的 Responses 接口生成原创成年角色，以及正常退出指定开发版。接口返回透明 PNG，885 × 1778，未单独回显实际绘图模型。原图存放于 `apps/mac-devpilot/Apps/MacDevPilot/Assets.xcassets/Xingli.imageset/Xingli.png`，SHA-256 为 `9412fda7b8b0832571b6058ef1a712dbc016f13d1057e54f1bfd744533d88f27`。首次选择星璃使用半身裁剪，可选全身。写真保持静态，两种 SceneKit 外观继续支持姿态变化。伴侣总开关与当前用户的外观选择没有被安装步骤改写。

- `verify-companion-runtime.py` 89 项断言通过，含两种写真单击、通话保持、无渲染计时器和恢复 3D。音频使用替身。`verify-companion-ui.py` 3371 项原生、9 项静态检查通过，含四主题下的 128 次留白点击。两项均为隔离宿主验证。
- Release 0.1.9 (10)，本机临时签名，未公证。构建前后 212 个输入的 SHA-256 匹配。打包、校验和、严格签名、双架构和包冒烟检查均退出 0。最终证据见 `portrait/release-provenance.json`、`releasePortrait.log` 和 `installedPortrait.log`，取代上文的旧候选。
- 已在备份后正常退出开发版，原子替换并重新注册 `/Applications/MacDevPilot.app`，两次确认从该路径启动的唯一实例，PID 20400。应用、Runner 和 Assets.car 与候选一致。通过 AppKit 加载安装版写真并确认透明通道，检查权限说明和应用图标。托管和默认 tmux 会话列表均未变化。回滚副本位于 `apps/mac-devpilot/build/rollback-ms1knt8p/MacDevPilot.app`。
- 系统报告普通话支持本机识别，9 个 Apple 普通话音色。没有自动申请麦克风和语音权限。实机全双工、回声、打断延迟、物理点击及真实剪贴板写入未验证。

| 文件 | 最终 SHA-256 |
| --- | --- |
| MacDevPilot | `56619d3477997217709f32702aa1a894353f1be937e07eafea30a6848b2d2f55` |
| DevPilotRunner | `b2631d9636357db04e6e936ab38629af3e29fa13846b2fdc9ad6b541319fa24e` |
| Assets.car | `1625cd8d12caa753062bf66e0c55e1a621ccbf8d541cc45f2fb792ecc61b6a68` |
| DMG | `c17e250b96c41eaa7cfa102212daa03369a9dae55cbbadf9ba1b787dbcaeaac9` |

## 写实 3D 和口型同步验收（2027-01-02 上海时间）

本轮在 macOS 27.3.1 arm64、Swift 6.4.4 上运行，基于 `e01145b2568a6431f547f7f19b9d7f3f87eab2d7` 的未提交工作树。以下日志相对于 `apps/mac-devpilot/build/evidence/core-parallel-2Z2OKx/`。最终各项命令均退出 0。

- `python3 apps/mac-devpilot/scripts/verify-companion-voice.py --synthesize` 的 95 项断言和 110 帧离线播放器验证通过。`verify-companion-runtime.py` 的 94 项隔离宿主断言通过，含外观切换和说话结束后停止渲染。详见 `live3dAudio.log`。
- `python3 apps/mac-devpilot/scripts/verify-companion-ui.py --output-dir /tmp/companion-live3dUI-2Z2OKx` 通过 3371 项原生、9 项静态检查，四主题共 96 张页面截图。详见 `live3dUI.log` 和输出目录中的 `provenance.json`。
- UTC 17:00 至 17:03（1 月 1 日）运行 `apps/mac-devpilot/scripts/build-app.sh --configuration Release --local`、包冒烟、严格签名、打包和清单校验。213 项源码及资源构建前后匹配。Release 0.1.9 (10) 本机临时签名，未公证。主程序与 Runner 均含 arm64 和 x86_64。见 `live3dBuild.log` 和 `live3d-release/release-provenance.json`。
- `python3 "$e/install.py" live3d-release` 正常退出旧 PID 20400，备份到 `apps/mac-devpilot/build/rollback-1d9kf7be/MacDevPilot.app`，原子替换并重新注册。两次确认从 `/Applications/MacDevPilot.app` 启动唯一实例 PID 44686。签名、程序摘要、资产、权限说明和 tmux 会话列表校验通过。见 `live3dInstall.log`。主程序 SHA-256 为 `038433109bbaeee50e741129040b0bb89b18eacf2ed1148a163bba7a948066a4`。
- `python3 apps/mac-devpilot/scripts/verify-companion-maid.py --portrait "$e/real3d/bundle.png" --output-dir "$e/real3d/installed"` 在隔离进程中使用安装版导出的纹理和婷婷音色，生成 `real3d/installed/Xingli.mov`。4.7 秒共 141 帧，105 个有声区间均带动口型，音轨逐字节回读匹配，停止后口颌差异为零。详见 `live3dBundleMovie.log` 和影片目录中的 `receipt.json`。
- UTC 17:09 的 `live3dClock2.log` 记录了单独编译的实时输出探针，语音源副本仅设置播放器音量为零。正常播完 83 次口型回调，打断场景 13 次，两次均闭嘴且随后 250 毫秒无过期回调。麦克风授权未变。

写实形象是单视角纹理的小角度半身模型。声学特征估算口型，不区分具体音素。安装应用的真实麦克风对话、扬声器声学延迟、物理点击与 Intel 实机运行仍未验证。

## 星璃转头、朗读和中文神经音色（2027-01-02 上海时间）

本轮验证日志位于 `apps/mac-devpilot/build/evidence/core-parallel-2Z2OKx/`。安装脚本及模型摘要见 `installVoice.log` 和 `kokoroModel.log`。安装的独立语音包约 279 MiB，三种女声分别使用 zf_001、zf_002 和 zf_003。离线识别还原了主要对白，开头和姓名存在同音误识。见 `xSamples.log`。

- `expressiveFinalCheck.log` 记录 102 项宿主断言、95 项语音断言、三档 Apple 韵律和 Kokoro 影片验证，退出 0。覆盖无麦克风朗读、重播、停止、静音、Option 拖动和面板位置。
- `expressiveUI.log` 与 `/tmp/companion-expressiveUI-2Z2OKx/` 记录 3371 项原生和 9 项静态检查，四主题 96 张页面截图，退出 0。
- `expressiveBuild.log` 与 `expressiveInstall.log` 记录通用 Release 0.1.9 (10) 本机临时签名构建、包检查、签名校验、213 项源码资源校验及安装，退出 0。备份在 `apps/mac-devpilot/build/rollback-fcnloffp/MacDevPilot.app`。正常退出 PID 44686 后从 /Applications 启动唯一实例 PID 73696。主程序 SHA-256 为 `21fc2b7f414ef2cb812456234387b266cd8f599bdebe5cf6d54666700aecc8ae`。
- `minstalled.log` 记录使用安装版纹理与本机 Kokoro 的独立渲染。影片 `expressive/installed/Xingli.mov` 共 154 帧，101 个有声区间均带动口型。固定姿态下口颌外差异为零，停止后口颌区有一个像素变化。音轨回读、左右转头和复位通过。
- `expressiveClock.log` 记录播放器音量置零的独立探针。预热中停止、自然结束、播放中打断均通过。首个口型事件耗时 2.21 至 2.32 秒，正常结束与打断分别回调 104 和 13 次，末尾合唇，250 毫秒内无陈旧回调。

本轮使用单视角贴图和有限转角，口型按声学特征估算。未用真实麦克风、扬声器、物理点击或 Intel 实机验收。未更改用户选择的外观、语音或系统权限。

## 语音首次授权、离线普通话和 SwitchHosts（2027-01-02）

本轮日志相对于 `apps/mac-devpilot/build/evidence/core-parallel-2Z2OKx/repair/`。安装包使用本机临时签名。用户目录的独立语音包不包含在 DMG 中。

- 两份安装版崩溃报告均显示 Speech 权限回调在默认后台队列进入 `CompanionDuplexVoice.authorizeSpeech` 后触发 `_dispatch_assert_queue_fail`。其中一次为 `frozen/` 构建，系统已允许两项权限。改为显式可跨队列的授权、音频采集和识别回调，仅在主线程更新会话状态。旧会话的授权结果不能启动新会话。
- `permission/voice.log` 记录 `python3 apps/mac-devpilot/scripts/verify-companion-voice.py --synthesize --whisper` 退出 0。115 项断言包括从后台队列触发过期授权和当前拒绝回调。三档 Apple 音色韵律通过。本机 Kokoro 合成的“你好”和“现在几点了”通过生产检测器、断句和 Whisper Turbo 识别，首轮含加载约 4.68 秒，第二轮约 0.67 秒。静音和取消通过。这里没有采集真人语音。
- `permission/runtime.log` 记录 `verify-companion-runtime.py` 退出 0，隔离宿主通过 102 项断言。涵盖显式开启、本机回复、朗读、打断、关闭和口型。开放问答需另行启动本机大模型。
- `verify.log` 记录六种 Kokoro 女声升级校验。`samples/` 保留旧版星璃、知夏、若澜和舒宁同句试听。`playback.log` 为静音输出探针，预热中停止、自然结束、播报中打断均通过，首个口型约 2.93 至 3.07 秒。自然度需实际听评。
- `apps/mac-devpilot/build/evidence/hosts-discoverability-20270102-final-r2/REPORT.md` 记录四主题 259 项检查和 28 张原始截图。紧凑侧栏仍为 69pt，显示 Hosts，宽侧栏及菜单显示 SwitchHosts。通过合成配置验证新建、编辑和预览，不写入系统 Hosts、不提权。
- `permission/ui-final.log` 和 `permission/provenance.json` 记录四主题原生 3371 项、静态 9 项、96 张页面截图，退出 0。原始图目录见 `permission/ui-path.txt`。
- `permission/command.txt`、`build.log`、`install.log`、`verify-install.log` 记录 Release 0.1.9 (10) 本机双架构构建、包冒烟、严格签名、DMG 及校验和、213 项源码校验和原子安装通过。备份为 `apps/mac-devpilot/build/rollback-oriwd3jf/MacDevPilot.app`。主程序 SHA-256 为 `50a45385cbd03658be0df5e0c2f62517d6cdd16e0d5e5f1179282344c4290535`。
- `permission/ax.json` 和 `permission/live.log` 记录安装版 PID 33735 实际切换到 SwitchHosts、新建和预览入口、伴侣页面和自动音色知夏。第一次授权和第二次直接启动均进入 Whisper 本机识别已开启。两次关闭后界面显示麦克风已关闭，两个识别子进程均退出，主进程稳定。未验证真人问答内容、实机扬声器回声和打断延迟。未保存麦克风音频或对话文本。
- `permission/film.log` 记录安装版纹理与默认知夏离线影片 `permission/film/Xingli.mov` 通过 30 fps、181 帧、117/117 个有声区间口型、音轨回读和有限左右转头检查。固定姿态下口颌外差异为零。

## 中文表现力与设置双语（2027-01-02）

以下语音证据相对于 `apps/mac-devpilot/build/evidence/core-parallel-2Z2OKx/repair/drama/`。未上传用户文本或克隆真人声音。

- 旧 Kokoro 六音色使用不同说话人。温柔、明快和沉静只改变速度。独立探针对 72 字首段测得 16.68 秒与 16.51 秒，均超过原 15 秒首包期限。可能触发系统默认音色，缺少用户那次播放的记录。Kokoro 首包期限改为 30 秒，Qwen3 为 60 秒。收到音频后不得重播整句。
- 本机独立安装 MLX 4-bit Qwen3-TTS 1.7B CustomVoice，版本 `f35faf19b0cc2160865af64ecf0f22f83d335135`。见 `files.json` 和 `fetch.log`。普通话自动模式首选 Vivian，可改选 Serena。保留手选音色。说话风格传入自然语言表演指令。模型在全双工授权后预热，流式输出单声道 24 kHz 音频，空闲 60 秒回收。模型不随 DMG 分发。
- `demo.py` 和 `demo.log` 记录同句台词的 Kokoro 知夏、Vivian 两种情绪和 Serena 样本。B、C 使用相同随机种子和声线，仅换表演指令，分别为 4.32 秒、6.88 秒。`presets.py` 调用已安装的语音包，用实际试听文案独立生成两种音色的三种日常风格。离线页 `同句试音.html` 的十段内嵌 WAV 与原文件逐字节相同，详见 `final/listening.log`。自然度仍需听者评估。调研依据为 Qwen3-TTS 的 CustomVoice 文档与 ElevenLabs 的 Dubbing Studio 和 Voice Changer 文档，离线页附原始资料入口。
- `test-companion-qwen.py` 和 `test-companion-kokoro.py` 分别通过 3、10 项。`voice2.log` 记录 115 项合成断言、三档 Apple 韵律和两轮合成语音输入的 Whisper 测试。`runtime.log` 包含 102 项宿主断言。`ui-final.log`、`ui-result.json` 和 `source-audit.json` 记录四主题 96 张页面截图、3371 项原生和 9 项静态检查。
- `playback.log` 的静音输出探针测得首个口型事件冷启动 18.52 秒、暖启动 1.77 秒。预热中停止、自然结束、播放中打断均通过。此为单次样本，不含识别和大模型回答时间。`film.log` 和 `film/receipt.json` 记录候选纹理与 Qwen3 Vivian 离线渲染 176 帧，77/77 个有声区间带动口型，停止后口颌差异为零。渲染仍使用有限转角的单视角纹理，按音频估计口型。
- `ax.json` 与 `sample.log` 记录安装版 PID 78550 点击试听后的 Qwen 子进程、停止朗读按钮及恢复后的试听按钮，麦克风保持关闭。此版本与后续构建的 213 项输入仅确认弹窗的无障碍容器有差异。
- 设置侧栏 17 项、分组、标题、主机映射页面、菜单入口和搜索按首个可用的中英文偏好切换。中文为“主机映射”，英文为“Hosts Manager”，窄栏为“映射”或“Hosts”。旧名称保留为搜索别名。其他模块的详情并未全量翻译。
- `apps/mac-devpilot/build/evidence/hosts-localization-20270102/REPORT.md`、`FINAL-RESULT.json` 和 `run-r6/` 记录四主题 96 张原始截图、14 张拼图，中文 290 项页面和 132 项入口检查，英文 293 项页面和 145 项入口检查。覆盖新建、编辑、启用、预览、取消、键盘拒绝批准和搜索。确认弹窗的 AXGroup 和确认按钮分别保留标识。原始测试的前台应用发生变化，测试程序自身未激活。独立复验 `final/hosts-recheck/{zh-Hans,en}/result.json` 两种语言的页面与入口前台 PID 均保持不变。合成目标未变，无提权调用，未修改系统 Hosts。
- `final/command.txt`、`final/build.log` 和 `final/install.log` 记录通用 Release 0.1.9 (10) 本机临时签名构建、包冒烟、严格签名、挂载校验、源码摘要与原子安装均通过，构建和安装退出码均为 0。正常退出 PID 78550，备份到 `apps/mac-devpilot/build/rollback-fmtorzul/MacDevPilot.app`。安装版主程序 SHA-256 为 `88ec0a1ff14de01d39f4bccc0a006d99695c22bd68de8cbcd9860f3a04e6937d`，候选纹理与安装版提取结果逐字节相同。未公证，未发布。
- `final/ax.json` 和 `final/live.log` 记录安装版 PID 94810 打开“主机映射”和“伴侣 → 语音与决策”。系统重新请求权限后进入“普通话 · Whisper 本机识别已开启”，识别及合成子进程为 1182、1187。关闭全双工后界面显示“已停止 · 麦克风已关闭”，两个子进程均退出。独立点击试听时仅启动 Qwen3 进程 2023。下一次观察时全双工已由另一操作开启，因此没有取得本次试听自然结束的单独证据，也未中止新会话。未读取真人对话文本或保存录音。没有验收真人问答内容、实机扬声器回声和打断延迟。

## 语音浮窗、网关与重装验收（2027-01-02）

本次用户追加授权扩展了原先的本机问答范围。伴侣可复用 AI 网关中的 FireAI 连接，默认安装不会自动启用外发。当前设备按授权启用了普通问题与语音转写、共享人设与相关记忆、钥匙串保存。共享最多三轮云端历史、三条相关显式偏好摘要以及当前名字与交互风格。改名指令、原始音频、敏感请求及本机资料不交给 FireAI。仅当固定服务名在本机全部解析为虚拟地址时，使用 Cloudflare HTTPS DNS 查询该域名。原始密钥不进入代码、配置文件、测试夹具或交付记录。

以下相对路径以 `apps/mac-devpilot/build/evidence/xiaozhi-frLAFh/` 为基准。

- `after-receipt/unit-parallel.txt` 与 `unit-parallel.txt` 记录连续两次 `scripts/verify.sh unit-parallel` 成功，退出码均为 0。每轮包括 20 项 XCTest、187 项时序、17 项性能及 733 项其余测试。修正进程夹具启动竞态、终止轮询边界和空连接超时的 FIN/ECONNRESET 差异。
- `hud/ux-report.md`、`hud/audio-report.md` 为两份改造前独立静态审查。`hud/ui/captures/ui-result.json` 记录设置 3784 项检查零失败。`hud/alf/result.json` 记录 Alfred 宿主 274 项断言通过。`hud/{midnight,daylight,pine,dusk}.log` 各通过 154 项宿主断言，使用独立偏好、虚拟音频和模拟网关，含 500 轮裁剪与改名前署名。`hud/voice-panel.png` 与 `hud/verified.png` 为原生夹具拼图，浅色选择使用夜航浮窗。
- `hud/voice.log` 记录 126 项模拟断言、三种系统音色风格、口型帧、两轮离线 Whisper 和取消通过。`hud/roundtrip.log` 用离线转写检查「好，以后我就叫小智。」和「我是小智。」。未修改用户的实际人设名。`oneavatar/report.md` 记录桌宠与伴侣共享桌面形象的状态测试。
- `build.log`、`install.log` 和 `reinstall.log` 分别记录通用 Release 0.1.9 (10) 本机临时签名构建、安装、同包覆盖安装，均退出 0。旧版备份在 `apps/mac-devpilot/build/rollback-8r7q9w2b/MacDevPilot.app`。覆盖安装后主程序 SHA-256 为 `262cf26dc981bace5d2961c968d937f22fb6979acaa0f8d1239b60ca5a5bba69`，主程序与 helper 含 arm64 和 x86_64。未经公证，未发布。
- `hud/persist.log` 和 `hud/persist-again.log` 记录重启及覆盖安装后的配置状态。安装版首次取密钥时等待系统授权，首轮回退本机。覆盖安装后 PID 40203 的浮窗通过真实网关完成两轮文字问答。第一轮给出虚构河名「星芒河」，第二轮仅问「它叫什么？请只写出全名。」，两轮记录均标注 FireAI · gpt-6-luna，均返回「星芒河」。未测得精确首字延迟。后续不同签名仍可能要求系统授权。
- 实机通过设置关闭了原有「点击穿透」，单击形象打开浮窗。已验证键盘输入、隐藏字幕、⌘Y 找回本场记录、⌘W 关闭并重开为空，麦克风关闭。设置显示 ⌃⌥Space 注册成功，后台合成组合键未触发全局唤起，未进行实体键盘验证。本轮未验证真人全双工、扬声器回声和打断时延。

## 语音唤醒与登录后预热（2027-01-02）

本次证据以 `apps/mac-devpilot/build/evidence/voice-next-47mqFc/installed/` 为基准。伴侣启动时默认预热，语音唤醒另行选择，未代改系统登录项。快捷键默认 ⌃⌥Space 开窗、⌃⌥⇧Space 直接开麦。单独叫名后在新的通话首帧答「在呢」，手动开麦仅响短提示音，静音抑制两者。锁屏期间暂停预热和监听。

- `scripts/verify.sh unit-parallel` 退出 0，`unit-parallel.txt` 记录 20 项 XCTest 和 187、17、733 项 Swift Testing，合计 957 项。Swift 格式严格检查退出 0。
- `scripts/verify-companion-runtime.py` 在 midnight、daylight、pine、dusk 各通过 196 项断言，使用独立偏好、虚拟音频和模拟热键。覆盖普通话语过滤、叫名后问名、手动开麦、空闲恢复、试听互斥、锁屏、睡眠、权限拒绝和过期回调。模拟语音快捷键同步派发耗时 11.45 至 33.43 毫秒，未包含实体键盘、系统授权和音频硬件。`scripts/verify-companion-ui.py` 通过 3980 项检查，见 `ui/captures/ui-result.json` 和原生浮窗拼图 `contact.jpg`。
- `scripts/verify-companion-voice.py --synthesize --whisper --qwen` 退出 0。`voice.log` 记录 156 项模拟断言、系统音色离线合成、Whisper 连续识别和 Qwen 离线渲染。合成输入识别首轮 4.505 秒、第二轮 0.713 秒。Qwen 首段音频分别为 11.533 秒和 0.674 秒。单独预热 10.007 秒后可接管 Whisper 与 Qwen，「在呢」缓存读取并重采样 4.989 毫秒。两轮文本不同，以上为单次样本，不代表端到端唤醒延迟。
- `build.log`、`install.log`、`post-install.log` 退出 0。通用本机临时签名应用 0.1.9 (10)，主程序 SHA-256 为 `02814205b89657263af73afce00a5d1383a6ba77a17f711821a51e617769c510`。安装后唯一进程 PID 19800。旧包留在 `apps/mac-devpilot/build/rollback-mzvhz973/MacDevPilot.app`。网关地址、模型匹配、钥匙串条目元数据和伴侣设置复核通过，未发起实际网关请求。
- 辅助检查 `../final/alf.log` 记录 Alfred 宿主在锁屏环境等待 Settings 进入全屏超时，退出 1。当前安装版的实体快捷键、真人叫名、用户听感、声学回声消除、实际登录和解锁后预热仍未验收。

## 语音唤醒实机复测（2027-01-02）

本次使用 macOS 27.3.1 arm64、Swift 6.4.4。证据目录为 `apps/mac-devpilot/build/evidence/voice-next-47mqFc/live/`。真人验证只记录开关、状态和预定测试词是否出现，不保存麦克风录音。

- 首轮本机听写返回 201，系统报告 Siri 与听写关闭。已安装 Whisper 的环境改用本机 Whisper 待机，未调整系统听写设置。更新后 `build.exit`、`install.exit` 为 0，安装版主程序 SHA-256 为 `f0de128f23836ec023812788282e7cb9d7f7ff78131194791e20e775f45282c4`。串行复测 `check/` 四主题各 196 项断言、3980 项 UI 检查、156 项语音断言和离线 Whisper、Qwen 探针通过。并行运行时部分编译和合成超时，原日志保留。
- `actual.log` 对应用户尚未开口的待机窗口。随后 `human.log`、`human-retry.log` 记录两次先显示待机、随后要求重新打开唤醒。后一次用户确认已叫名且无反馈，安装版显示 Whisper 未响应。麦克风首帧早于识别就绪，旧提示不能证明模型已经能工作。旧错误未区分加载、解码和进程退出，无法仅凭界面判定故障阶段。关闭测试开关后复核全双工和语音唤醒均关闭。
- 新版在待机和预热路径用合成脉冲先跑完 Whisper 首次推理。预热期间丢弃输入，不报告待机就绪。Qwen 预热等待识别器完成启动。修正持续语音检测对长硬件缓冲的时间计算。约 09:42 UTC 执行 `python3 apps/mac-devpilot/scripts/verify-companion-voice.py --whisper` 退出 0，见 `ready/first.log`。158 项模拟断言通过，合成输入首次推理 13.86 秒，口令识别与交接 2.47 秒，之后四轮连续识别及停止通过。均为隔离探针耗时。
- `ready/full-build.log` 的全量构建在 Vite 阶段由本次操作主动终止（143）。核对网页及锁文件无变更后复用同一工作树上一包的已签名 ToolDock 资源。后续用证据目录内的 `native.sh` 按原 Release 参数构建双架构主程序和 Runner，重验网页资源、签名、DMG 及哈希。约 09:54–10:07 UTC 的 `ready/build.exit`、`ready/install.exit` 均为 0。主程序 SHA-256 为 `f8579cef9c2c165bdba27e296e5bcfe83502603c8967ab8c3fc1402e8ba5ec8c`。
- 系统重新授权后，`ready/human.log` 记录识别就绪后约 30 秒发生解码超时或退出，用户反馈叫名无反应。临时关闭预加载后的 `ready/solo.log` 待机三分钟无报错，用户仍反馈漏唤醒。短句识别改为不解码时间戳并按音频长度限制输出。安装版临时使用只记录时长及口令分类的识别脚本，测试结束已撤除诊断。10:20:48 UTC 收到 1.7 秒音频，解码耗时 11.20 秒，10:21:01 UTC 观察到全双工开启，浮窗可见。用户确认只听到「在呢」。10:22:16 恢复待机，10:22:30 已关闭唤醒。见 `ready/counts.log`、`ready/diag2.log`，日志使用当地时钟 UTC+8。不能由这些记录确认后续回答或精确空闲时长。
- `ready/loop.log` 对应合成音频经正式识别器、隔离宿主及 Qwen 渲染出「在呢」「我是小智」和报时三段音频，退出 0。此前单独试跑曾在编译宿主时超时。离线文件 `xiaozhi.wav` 由测试音频拼接，无用户录音。此证据不代替真人会话或实际出声。
- `fast/first.log` 记录约 10:27 UTC 执行 `python3 apps/mac-devpilot/scripts/verify-companion-voice.py --whisper`，退出 0。160 项模拟断言、Tiny 待机首次推理 2.85 秒、口令与交接 0.069 秒，后续两轮问题分别为 2.10 秒和 0.87 秒，另有连续两轮与取消检查。该耗时只适用于合成输入。已恢复预加载，原先省略的默认值现显式保存为开启。
- 10:28–10:31 UTC 用 `fast/native.zsh` 和 `fast/install.zsh` 完成本机临时签名双架构更新，均退出 0。沿用已验证的 ToolDock 资源，主程序 SHA-256 为 `570f0c65fa530f64205f3bbffd018a1fdf58d3897eb0a93a6b13e7e61cc2af1f`，唯一安装版 PID 41686。上一版留在 `apps/mac-devpilot/build/rollback-rui3d6qw/MacDevPilot.app`。本机语音包独立于 DMG，已同步识别脚本并绑定已有 Tiny 权重。检查签名、网关与钥匙串条目元数据、安装前后的伴侣设置，结果一致。
- `fast/human.log` 记录安装版进入待机、10:32:48 UTC 唤醒转为全双工、10:33:53 恢复待机。观察到 432×474 的伴侣浮窗。10:34:15 关闭临时唤醒，`fast/last-state.log` 确认预加载开启、静音关闭、唤醒和全双工关闭。没有用这些状态估算真人唤醒延迟，也未凭此认定后两次问答都实际出声。
- 10:34–10:37 UTC `fast/loop.log` 通过合成叫名、问名、报时、197 条隔离宿主断言和 Qwen 三段渲染。命令 `python3 apps/mac-devpilot/scripts/verify-companion-voice.py --synthesize --whisper --qwen` 退出 0，见 `fast/voice.log`。Swift 严格格式检查和 `git diff --check` 退出 0。
- 初次合成回读报时与文本差两分钟，未区分识别误差与合成误差。只对本地固定报时改用中文数字和单位，已更新本机 Qwen 脚本。10:39–10:40 UTC `python3 -B apps/mac-devpilot/scripts/test-companion-qwen.py` 通过 4 项，`python3 apps/mac-devpilot/scripts/verify-companion-voice.py --qwen` 退出 0。合成回读的「我是小智」「十八点三十五分」符合输入，短应答回读有异文，不能由此证明真人听感或无杂音。见 `fast/readback-final.log`。

## 伴侣模型问答、天气与浮窗复测（2027-01-02）

本次在 macOS 27.3.1 arm64、Swift 6.4.4 上进行。下文路径相对 `apps/mac-devpilot/build/evidence/voice-next-47mqFc/live/`。安装均基于当前工作树的双架构原生 Release 与同工作树上一包中已验签的 ToolDock 静态资源。未重新构建 Web，未公证或发布。保留用户已有服务与偏好。系统钥匙串由用户在系统弹窗自行处理。

- 11:36 UTC 第一次安装见 `brain/deploy.log`，主程序 SHA-256 `6b9f6d00b68a169dc7882ca45de9eb59cf86b62e58edbb4182d687ae52743394`。安装版 PID 21327 输入「请问现在是几点了呀？」本机报时成功。输入杭州骑行问题时遇到系统授权，取消后忙碌状态仍未清除。减号、点击形象恢复及 ⌘M 收起通过。未将界面上的网关名称当作实际调用结果。
- 11:49–12:01 UTC 第二次构建及安装见 `authorization/{validation,build,deploy}.log`。PID 34959，主程序 SHA-256 `3aa6313112d569e527e085c3f00510d16816be526fe0ee7b613ffadf6b07caf1`。四主题分别通过 242 项隔离宿主断言，含取消尚在等待钥匙串的请求、晚到回调隔离与复用同一次读取。独立运行 `python3 apps/mac-devpilot/scripts/verify-companion-ui.py --output-dir <evidence>/authorization/ui` 退出 0，3980 项检查零失败。
- 第二次安装后在真实浮窗以文字提问。报时直接返回。首次杭州骑行提问等待授权后退回本机模型，模型在没有预报的情况下给出带伞建议。后续重新输入「明天去杭州骑车，雨衣占地方，值得带吗？」后，模型主动提出查询杭州天气。用测试城市完成本场确认后，实际显示 FireAI · gpt-6-luna · Open-Meteo，依据预报建议优先防风。追问「那我只能带一件，冲锋衣还是抓绒？按刚才的行程说说理由。」时结合骑行和低温建议冲锋衣。再问「还记得我刚才打算去哪里、怎么去吗？」时错误触发私密记忆提示。此轮发现促成本机模型、授权失败、工具边界与会话指代修订。核验只使用预设问题，没有采集麦克风。
- 12:07–12:14 UTC 中间版本通过 248 项隔离宿主断言及 Release 构建。真实 Ollama 本机探针遇到夹杂说明的查询和日期数字误判，见 `context/{local,more,variants,chinese}.log`。停止尚在等待的旧版本剩余主题检查（143），未安装该包。保留云端严格协议，允许校验通过的中文相对日期，流式文本遇到跨块工具标记即停止展示，拒绝夹带无关文字的查询。
- 12:15 UTC 执行 `swift test --package-path apps/mac-devpilot/Packages/DevPilotCore -Xswiftc -strict-concurrency=complete -Xswiftc -warnings-as-errors --filter 'CompanionDialogueToolsTests|CompanionLocalQuestionTests|CompanionCloudGatewayTests'` 通过 20 项，`apps/mac-devpilot/scripts/verify.sh unit-parallel` 退出 0。20 项 XCTest、187 项时序、17 项性能及 740 项其他 Swift Testing 合计 964 项。Swift 格式严格检查及公开天气服务请求通过，详见 `grounded/{validation,focus-final,public-final}.log` 和 `grounded/unit-parallel.txt`。
- `grounded/local.log` 记录真实本机 devpilot-qwen2.5:3b 通过 Core 回环网关记住虚构船名和货物，提出杭州明天的天气查询，并在注入合成预报时生成建议。12:17 UTC `grounded/audio/demo.py` 用 Kokoro 合成两句输入，经过已安装的 Whisper、Core 回环网关、本机语言模型及 Qwen3 语音合成，退出 0。追问正确说出白云号和七筐橘子。首段 PCM 耗时分别为 10.993 秒和 0.696 秒，首次包含模型冷启动。音频回读首轮「载」转写为「在」。见 `grounded/audio/result.log` 和 `grounded/audio/xiaozhi.wav`。该探针使用合成输入与独立上下文，不测真人听感、硬件采集、声学回声或实际唤醒延迟。
- 12:15–12:22 UTC `zsh grounded/finalbuild.zsh` 退出 0。原生 Release 编译、应用签名、静态资源、DMG 及哈希检查成功。12:22–12:24 UTC `python3 grounded/four.py` 复用项目 `verify-companion-runtime.py` 的 Swift 宿主源码，编译一次并以独立临时偏好和目录分别启动四个进程。midnight、daylight、pine、dusk 各 248 项断言通过，每主题 14 张截图。检查 `grounded/check/contact.jpg` 的待机、思考和记录布局。用 `grounded/ui-integrity.py` 核对独立 UI 审核脚本及全部七个输入与上一次 3980 项检查完全一致，详见 `grounded/ui-check.log`。覆盖标题区拖动、减号、⌘M、取消与下一轮、恢复通话、重开定位、显示器移除、授权读取隔离、本场追问、拒绝私密资料和工具标记过滤。模拟网关的通过只证明路径和数据边界。
- 12:24 UTC `zsh grounded/deploy.zsh` 退出 0。正常退出 PID 34959，原包保留在 `apps/mac-devpilot/build/rollback-3mtwk2k4/MacDevPilot.app`。原子替换后仅有安装版 PID 59515。12:25 UTC `codesign --verify --deep --strict /Applications/MacDevPilot.app`、`python3 grounded/finalverify.py`、252 个源文件哈希复核、网关与伴侣配置摘要对比、钥匙串条目元数据检查、tmux 会话对比与 `git diff --check` 全部退出 0。双架构主程序 SHA-256 `b2f1c44610a239f106ae99dd6c29ba270b250a6a986cba0cc036ac2e41f0023f`，详见 `grounded/{install,deploy,post,finalverify}.log`。预热开，唤醒关。安装时屏幕已锁定。最终签名版本的首次钥匙串授权、真实 FireAI 连续追问和真人麦克风交互尚未验收。
