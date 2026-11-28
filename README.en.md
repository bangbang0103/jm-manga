<div align="center">
  <img src="docs/assets/icon.png" alt="JM Manga icon" width="88">
  <h1>JM Manga</h1>
  <p>A clean manga reader app for iOS and Android (with Windows / macOS desktop builds in Alpha), built with Flutter and connecting directly to third-party public interfaces.</p>
  <p>
    <a href="#features">Features</a> ·
    <a href="#installation">Installation</a> ·
    <a href="#development">Development</a> ·
    <a href="#acknowledgements">Acknowledgements</a> ·
    <a href="#license">License</a>
    &nbsp;|&nbsp;
    <strong>English</strong> / <a href="README.md">中文</a>
  </p>
</div>

> [!IMPORTANT]
> **Disclaimer**: This project is for personal learning and research only. It does not store or distribute any copyrighted content. All content displayed inside the app comes from third-party public interfaces, and the copyright belongs to the original authors. Please comply with your local laws and regulations. Commercial or illegal use is strictly prohibited.

---

## Features

| Area | Highlights |
| --- | --- |
| **Reading Experience** | **Vertical Scroll** and **Tap-to-Turn** modes; **double-tap focal zoom** and **pinch-to-zoom**; automatic per-chapter reading progress persistence |
| **Browsing & Discovery** | Home recommendations, category filters, daily/weekly/monthly rankings, and keyword search; chapter sorting, read-only comments, and spoiler masks |
| **Accounts & Library** | Anonymous local usage or multi-account switching (credentials encrypted in platform secure storage); local-first favorites with manual remote sync |
| **Cache & Network** | Disk LRU cache for covers and pages with smart eviction and one-tap cleanup; HTTP (`CONNECT`) proxy support and automatic domain routing |
| **UI & Diagnostics** | Light / Dark / System themes, English & Chinese localization, adaptive wide-screen layout, and multi-level log viewer/exporter |

---

## Installation

Download pre-built packages from the GitHub [Releases](https://github.com/bangbang0103/jm-manga/releases) page (each artifact includes a matching `.sha256` checksum file):

| Platform | Artifact | Notes |
| --- | --- | --- |
| **Android** | `jm-manga-apk-v<version>-android-<abi>-release.apk` | Releases provide per-ABI APKs (`arm64-v8a` for most modern phones, `armeabi-v7a` for older devices); universal APKs can be built locally |
| **iOS** | `jm-manga-unsigned-ipa-v<version>-ios-release.ipa` | **Unsigned IPA** — requires signing before installing on non-jailbroken devices |
| **Windows / macOS** *(Alpha)* | `jm-manga-desktop-v<version>-<platform>-<arch>-release.zip` | Portable zips built locally (not included in automated Releases yet) |

### Android

1. Download the `.apk` matching your device architecture (`arm64-v8a` for most modern devices).
2. Transfer it to your Android device, tap to install, and allow installation from this source.

### iOS

The iOS artifact is an **unsigned IPA**. You need to sign it before installing on a non-jailbroken device.

#### Option A: Sideloadly (Recommended)

[Sideloadly](https://sideloadly.io/) is the easiest way to install unsigned IPAs without a paid Apple Developer account:

1. Download the `.ipa` file to your computer, then install and open Sideloadly.
2. Connect your iPhone or iPad to your computer via USB.
3. Drag the IPA into Sideloadly, enter your Apple ID, and start the installation.
4. On your device, go to **Settings → General → VPN & Device Management** and trust the developer certificate.

> [!NOTE]
> Depending on your Apple ID type, you may need to re-sign and reinstall the app periodically. This project does not provide an Apple Developer certificate.

<details>
<summary>Option B: Build and Install from Source (requires macOS + Xcode + Flutter)</summary>

Run on the iOS Simulator:

```bash
git clone https://github.com/bangbang0103/jm-manga.git
cd jm-manga/app
flutter pub get
flutter build ios --simulator
flutter install
```

To install on a physical iOS device, configure signing in Xcode and run:

```bash
flutter build ios --release
flutter install
```

You can also build an unsigned IPA with `flutter build ipa --no-codesign` (or run `./scripts/build-flutter.sh ios` from the repository root).

</details>

<details>
<summary>Windows / macOS (Alpha local build notes)</summary>

Desktop support is in Alpha and is not yet included in automated GitHub Releases:

- **Windows**: extract the locally built zip and run `jm_manga.exe`.
- **macOS**: extract the locally built zip to get `JM Manga.app` (ad-hoc signed, not notarized). If Gatekeeper blocks the first launch, right-click the app in Finder and choose **Open**.

</details>

---

## Development

Common commands (run inside `app/`):

```bash
flutter pub get
flutter analyze --fatal-infos
flutter test
```

Documentation:

- [Development Guide](docs/DEVELOPMENT.md) — local setup, coding conventions, and testing
- [Architecture](docs/ARCHITECTURE.md) — layering, state management, local storage, and network pipeline
- [Packaging Guide](docs/building-mobile.md) — per-ABI Android, iOS, and desktop build scripts
- [Codebase Overview](docs/CODEBASE.md) — directory layout and module index

---

## Acknowledgements

Standing on the shoulders of giants — this project would not exist without the work of the following open-source projects and maintainers:

- **[JMComic-Crawler-Python](https://github.com/hect0x7/JMComic-Crawler-Python)** by [hect0x7](https://github.com/hect0x7)
  - Served as an essential reference for web/mobile API design, encryption/decryption, and image unscrambling.
- **[JMComic-qt](https://github.com/tonquer/JMComic-qt)** by [tonquer](https://github.com/tonquer)
  - A cross-platform Qt desktop client that inspired the overall feature set and user experience direction of this app.

Thank you to all contributors for sharing their work with the community.

## License

See [LICENSE](LICENSE).
