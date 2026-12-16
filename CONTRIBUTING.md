# 参与 KuLyric 开发

欢迎提交可复现的问题、测试样例和小范围改进。使用问题可先查阅[使用指南](docs/guide.md)。

## 开发环境

在 macOS 上使用支持 Swift 6 的 Xcode 工具链。SwiftPM 管理 Swift 目标，Objective-C 桥接库由单独的脚本构建。无需酷狗账号或第三方 Swift 包即可运行测试。

```bash
swift --version
./scripts/build-bridge.sh
swift run KuLyric
```

调试前请先退出已安装的 KuLyric，避免两个进程共享配置与数据库。开发启动使用当前用户的数据目录；验证迁移时请使用临时目录中的测试数据库。

## 从哪里开始读代码

| 模块 | 职责 |
|---|---|
| [`Bridge/mr_bridge.m`](Bridge/mr_bridge.m) | 动态加载 MediaRemote，读取播放快照，通过标准输入输出收发命令、JSON 行和心跳 |
| [`KuLyricApp/Services`](Sources/KuLyricApp/Services) | 管理桥接子进程、过滤媒体来源、协调歌词请求、记录播放事件、注册快捷键 |
| [`KuLyricCore/Lyrics`](Sources/KuLyricCore/Lyrics) | `KugouTrackResolver` 只读关联 `RecentPlay → Allmusic → LyricAdjust`，通过 `filemgr.sqlite` 补充音频 Hash；本地文件索引、在线候选、版本匹配与 KRC/LRC 解析 |
| [`KuLyricCore/Models`](Sources/KuLyricCore/Models) | 录音身份、时间插值、歌词快照、配置和统计模型 |
| [`KuLyricCore/Storage`](Sources/KuLyricCore/Storage) | 会话划分、分时统计、SQLite 迁移与失败重试 |
| [`KuLyricApp/Overlay`](Sources/KuLyricApp/Overlay) | AppKit 面板事件、窗口锚点、SwiftUI 横竖排和 Core Text 字形测量 |
| [`KuLyricApp/UI`](Sources/KuLyricApp/UI) | 菜单栏、设置与统计面板 |

播放链路为 `MediaRemote → KugouPlaybackMonitor → LyricCoordinator → 歌词快照 → 悬浮窗`。桥接库由系统 Perl 的 DynaLoader 加载。修改播放协议时同时检查桥接端和 Swift 解码端，尤其注意不完整快照、重复事件与断连。

## 提交前检查

```bash
swift test
swift test -c release
./scripts/build-app.sh
codesign --verify --deep --strict dist/KuLyric.app
git diff --check
```

- [Core 测试](Tests/KuLyricCoreTests)使用临时目录、合成歌词和可控时间。增加匹配规则时，请同时提供应命中与应拒绝的例子。
- [应用测试](Tests/KuLyricAppTests)使用模拟 HTTP 响应与测试子进程。悬浮窗点击测试需要图形会话，没有显示器时会跳过。该测试只向测试窗口发送事件。
- 涉及配置或数据库变更时，补充旧版读取、重复启动与写入失败场景。不要把真实数据库、歌曲缓存、导出文件或带个人信息的日志提交到仓库。

## 按改动范围实机检查

1. **播放与歌词**：快速切歌、暂停恢复、拖动进度、同名不同版本及单曲循环。切到其他播放器后，确认酷狗控制按钮停用。
2. **窗口交互**：反复移入移出横竖排控制栏，测试点击、穿透、⌥ 临时解锁、⌘ 滚轮、全屏空间和外接显示器切换。
3. **统计**：检查跨午夜记录、暂停恢复计次、热力图明细与完整导出。确认睡眠唤醒后桥接能恢复。
4. **性能与共享**：用 Instruments 对比隐藏、暂停、横排、竖排和流光的 CPU 与能耗，观察主应用和桥接子进程；用系统录屏及会议接收端检查窗口可见性。

## 反馈与 Pull Request

在 [Issues](https://github.com/Shallow-dusty/KuLyric/issues) 中说明 macOS、芯片架构、酷狗与 KuLyric 版本、复现步骤、预期行为和实际结果。歌词问题可补充来源类型、歌曲版本、时长和偏移量；请勿粘贴完整歌词、访问参数或个人播放流水。

每个 PR 聚焦一个问题，写明改动原因、运行的测试和实机检查范围。界面改动可附使用「效果预览」生成的截图。提交前请确认你有权按本项目的 [MIT 许可证](LICENSE) 提供相关内容。
