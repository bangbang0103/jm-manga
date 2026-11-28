<div align="center">
  <img src="docs/assets/icon.png" alt="JM Manga icon" width="88">
  <h1>JM Manga</h1>
  <p>一个简洁的 iOS / Android 漫画阅读应用（Windows / macOS 桌面端处于 Alpha 阶段），使用 Flutter 构建并直连第三方公开接口。</p>
  <p>
    <a href="#功能特性">功能特性</a> ·
    <a href="#安装使用">安装使用</a> ·
    <a href="#开发与文档">开发与文档</a> ·
    <a href="#致谢">致谢</a> ·
    <a href="#许可证">许可证</a>
    &nbsp;|&nbsp;
    <strong>中文</strong> / <a href="README.en.md">English</a>
  </p>
</div>

> [!IMPORTANT]
> **免责声明**：本项目仅供个人学习和技术研究使用，不存储、不传播任何受版权保护的内容。应用内展示的所有数据均来自第三方公开接口，版权归原作者所有。请遵守当地法律法规，禁止将本项目用于任何商业或非法用途。

---

## 功能特性

| 类别 | 特性说明 |
| --- | --- |
| **阅读体验** | 支持**竖向滚动**与**点击翻页**两种阅读模式；支持**双击定点放大**与**双指捏合缩放**；自动记忆每话阅读进度并支持快速续读 |
| **浏览与内容** | 首页推荐、分类筛选、日/周/月排行榜与关键词搜索；详情页支持章节正倒序切换、只读评论与剧透遮罩 |
| **账号与收藏** | 支持匿名本地使用与多账号切换（凭据加密保存在系统安全存储中）；本地优先收藏夹并支持手动云端同步 |
| **缓存与网络** | 封面与正文图片采用磁盘 LRU 缓存与智能清理，内置缓存统计与一键清理；支持 HTTP（CONNECT）代理与接口节点自动选路 |
| **外观与诊断** | 浅色 / 深色 / 跟随系统主题切换，支持中英文界面与宽屏/横屏自适应；内置多等级运行日志查看与导出 |

---

## 安装使用

从 GitHub [Releases](https://github.com/bangbang0103/jm-manga/releases) 页面下载对应平台的安装包（每个产物均附带同名 `.sha256` 校验文件）：

| 平台 | 产物文件名 | 说明 |
| --- | --- | --- |
| **Android** | `jm-manga-apk-v<版本>-android-<abi>-release.apk` | Release 默认提供按 ABI 拆分包（现代手机选 `arm64-v8a`，旧设备选 `armeabi-v7a`），亦可本地构建通用包 |
| **iOS** | `jm-manga-unsigned-ipa-v<版本>-ios-release.ipa` | **未签名 IPA**，非越狱设备安装前需自行签名 |
| **Windows / macOS** *(Alpha)* | `jm-manga-desktop-v<版本>-<平台>-<架构>-release.zip` | 桌面端暂不随 Release 自动发布，可通过本地脚本构建；解压即用 |

### Android

1. 下载对应设备架构的 `.apk` 文件（大多数现代手机选择 `arm64-v8a`）。
2. 传输到 Android 设备并点击安装，按提示允许来自此来源的应用即可。

### iOS

iOS 发布包为**未签名 IPA**，在非越狱设备上安装前需要先签名。

#### 方式 A：使用 Sideloadly（推荐）

[Sideloadly](https://sideloadly.io/) 是在没有付费 Apple Developer 账号的情况下安装未签名 IPA 的最简单方式：

1. 下载 `.ipa` 文件到电脑，安装并打开 Sideloadly。
2. 用数据线将 iPhone / iPad 连接到电脑。
3. 将 IPA 拖入 Sideloadly，输入 Apple ID 后开始安装。
4. 安装完成后在设备上打开 **设置 → 通用 → VPN 与设备管理**，信任对应的开发者证书。

> [!NOTE]
> 未签名 IPA 的签名有效期取决于所使用的 Apple ID 类型，到期后需重新签名安装。本项目不提供 Apple Developer 证书。

<details>
<summary>方式 B：从源码构建并安装（需要 macOS + Xcode + Flutter）</summary>

安装到 iOS 模拟器：

```bash
git clone https://github.com/bangbang0103/jm-manga.git
cd jm-manga/app
flutter pub get
flutter build ios --simulator
flutter install
```

真机安装需要在 Xcode 中配置好签名证书与描述文件后执行：

```bash
flutter build ios --release
flutter install
```

如需自行打包未签名 IPA，可执行 `flutter build ipa --no-codesign`（或直接运行仓库根目录的 `./scripts/build-flutter.sh ios`）。

</details>

<details>
<summary>Windows / macOS（Alpha 本地构建说明）</summary>

桌面端目前处于 Alpha 阶段，界面与交互仍在持续打磨，暂未纳入自动 Release：

- **Windows**：本地构建压缩包解压后运行 `jm_manga.exe`。
- **macOS**：本地构建压缩包解压得到 `JM Manga.app`（ad-hoc 签名、未经 Apple 公证）；首次打开如被 Gatekeeper 拦截，在 Finder 中 **右键 → 打开** 即可。

</details>

---

## 开发与文档

常用检查命令（在 `app/` 目录下执行）：

```bash
flutter pub get
flutter analyze --fatal-infos
flutter test
```

相关文档：

- [开发指南](docs/DEVELOPMENT.md) — 本地环境配置、代码规范与测试方式
- [架构说明](docs/ARCHITECTURE.md) — 分层设计、状态管理、本地存储与网络管线
- [构建与打包](docs/building-mobile.md) — Android 分架构打包、iOS 与桌面端构建脚本说明
- [代码结构概览](docs/CODEBASE.md) — 目录结构与核心模块索引

---

## 致谢

本项目站在巨人的肩膀上，离不开以下开源项目及其维护者的贡献：

- **[JMComic-Crawler-Python](https://github.com/hect0x7/JMComic-Crawler-Python)**（作者：[hect0x7](https://github.com/hect0x7)）
  - 提供了完整的网页端与移动端接口解析、加解密及图片解码参考，为理解接口设计提供了重要基础。
- **[JMComic-qt](https://github.com/tonquer/JMComic-qt)**（作者：[tonquer](https://github.com/tonquer)）
  - 基于 Qt 的跨平台桌面客户端，为本应用的功能规划与交互体验提供了宝贵灵感。

感谢所有开源贡献者与社区的无私分享。

## 许可证

详见 [LICENSE](LICENSE)。
