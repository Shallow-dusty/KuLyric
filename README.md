<p align="center">
  <img src="docs/assets/icon.png" width="96" height="96" alt="KuLyric 图标">
</p>

<h1 align="center">KuLyric</h1>

<p align="center">
  Mac 版酷狗音乐的逐字桌面歌词与本地听歌统计<br>
  <a href="docs/guide.md">使用指南</a> · <a href="docs/guide.md#数据与隐私">数据与隐私</a> · <a href="CHANGELOG.md">更新日志</a> · <a href="CONTRIBUTING.md">参与开发</a> · <a href="LICENSE">MIT</a>
</p>

![KuLyric 横排逐字歌词、悬浮控制栏和竖排水墨歌词的效果预览](docs/assets/lyrics.jpg)

KuLyric 常驻 macOS 菜单栏，不占用 Dock。播放酷狗音乐时，歌词可以横排放在屏幕底部，也可以竖排贴在侧边。锁定后鼠标可以穿过歌词，按住 ⌥ 又能临时拖动。

- **逐字歌词**：优先按酷狗歌曲 ID 读取关联的 KRC，支持译文、横排罗马音、手动切换版本和单曲时间校准。没有逐字时间轴时可用 LRC。
- **桌面排版**：横排单行、双行或交替显示，竖排可选列方向。内置 6 套主题，可调整字体、描边、渐变和背板。
- **听歌记录**：从启动监听后开始统计。按天查看热力图、按星期和小时查看收听习惯，搜索历史或导出 CSV、JSON。

## 从源码运行

**[v1.1.0](CHANGELOG.md) 仅发布源码。** 需要 macOS 14 或更高版本、支持 Swift 6 的 Xcode 工具链，以及系统的 `/usr/bin/perl` 和 DynaLoader。请先安装 Mac 版酷狗音乐。项目没有第三方 Swift 包依赖。

```bash
git clone --branch v1.1.0 https://github.com/Shallow-dusty/KuLyric.git
cd KuLyric
./scripts/build-app.sh
open dist/KuLyric.app
```

点击菜单栏的音符图标。没有播放音乐时可以点「效果预览」试排版；播放歌曲后直接悬停在歌词上即可看到控制栏。

在「酷狗与行为」查看本地曲库状态。如果 macOS 限制访问，可[选择酷狗数据目录](docs/guide.md#允许读取酷狗曲库)并重试。

要安装到「应用程序」，先从菜单栏退出已运行的 KuLyric，再执行：

```bash
./scripts/build-app.sh --install
open /Applications/KuLyric.app
```

脚本按本机架构构建并进行本地 ad-hoc 签名。替换前会校验签名、架构和部署目标，旧版路径会打印到终端。升级、备份和卸载见[使用指南](docs/guide.md)。

## 快捷键

| 快捷键 | 功能 |
|---|---|
| ⌃ ⌥ ⌘ L | 显示或隐藏歌词 |
| ⌃ ⌥ ⌘ K | 锁定或解锁鼠标穿透 |
| ⌃ ⌥ ⌘ V | 切换横排、竖排 |
| ⌃ ⌥ ⌘ [ | 歌词提前 0.1 秒 |
| ⌃ ⌥ ⌘ ] | 歌词延后 0.1 秒 |

## 兼容性与隐私

- 播放监听使用 macOS 私有 MediaRemote 接口，系统或酷狗升级可能影响兼容性。默认只响应 Mac 版酷狗音乐（`com.kugou.mac.Music`）。
- 听歌统计和设置保存在本机。KuLyric 可只读查询酷狗本地曲库和歌词。在线搜词发送歌名、歌手和时长；启用本机匹配后还可携带当前酷狗歌曲 ID 与音频 Hash。在线匹配无需完全磁盘访问权限。
- 共享屏幕前，请用 **⌃ ⌥ ⌘ L** 隐藏歌词。不同录屏工具对窗口共享设置的处理不同。

## 参与项目

遇到问题可以[提交 Issue](https://github.com/Shallow-dusty/KuLyric/issues)。构建、测试、模块分工和复现信息见 [CONTRIBUTING.md](CONTRIBUTING.md)。

KuLyric 是独立开发的非官方客户端辅助工具，与酷狗音乐无隶属关系。项目源码采用 [MIT 许可证](LICENSE)，不包含音乐或歌词库。第三方服务、商标及歌词内容归其各自权利人所有。
