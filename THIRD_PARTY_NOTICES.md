# 第三方组件与素材

项目代码沿用根目录 `LICENSE` 的 GPL-3.0。该许可不能替代第三方组件和品牌素材本身的许可。

| 组件 | 仓库中的位置 | 来源与现有声明 |
| --- | --- | --- |
| TDLibFramework | Swift Package | [Swiftgram/TDLibFramework](https://github.com/Swiftgram/TDLibFramework)，固定 revision `7319af5d6c239bbb8e04bb30be8eb7bc1a5b70a2`；依赖自身声明见下载后的源码与 SDK |
| reCAPTCHA Enterprise | Swift Package | [GoogleCloudPlatform/recaptcha-enterprise-mobile-sdk](https://github.com/GoogleCloudPlatform/recaptcha-enterprise-mobile-sdk)，18.9.1；依赖自身声明见 SDK |
| RLottieKit / rlottie | `Vendor/RLottieKit` | 从现有 Telegram-iOS 本地包整理；保留包封装和 rlottie 源码中的 `COPYING`、`COPYING.MIT` 及文件头声明 |
| OpusBinding | `Vendor/OpusBinding` | 来自 Telegram-iOS；完整封装源码在 `Source/`，libopus 1.5.1 原始归档与 SHA-256 校验保留；许可见 `LICENSE-opus.txt` 和源文件头 |
| VideoStickerDecoder | `Vendor/VideoStickerDecoder`、`Sources/VideoStickerDecoder` | FFmpeg 与 libvpx；保留 LGPL、BSD、专利声明及固定版本源码下载／构建脚本 |
| Web 通话引擎 | `Vendor/TelegramWebCalls` | [Ajaxy/telegram-tt](https://github.com/Ajaxy/telegram-tt)，原始 revision 见 `UPSTREAM`；保留 `LICENSE`。fflate、esbuild 的固定依赖见 `package-lock.json` |
| WeUI | 界面样式参考 | 许可见 `LICENSE-WeUI.txt` |
| SwiftUI-WeChat | 部分界面素材 | 许可见 `LICENSE-SwiftUI-WeChat.txt` |

## 通话预编译库的来源缺口

`Vendor/TgVoipDynamic` 是原项目已有的 TgVoipFramework 动态隔离产物，包含 iOS arm64 与 Simulator arm64 切片。该库被主 App 直接使用。可选的 `Scripts/build-tgvoip-dynamic.sh` 只从外部提供的静态 xcframework 重新链接，不能从完整源码生成通话库。

现有工作目录没有足够记录来确认原始静态归档的准确下载来源、对应提交与全部内嵌依赖声明。因此，此次目录整理没有将该库描述为可完全复现的源码构建，也没有替它补写无法确认的许可。完整来源与分发所需声明仍待补齐。原始静态归档、其重复下载副本、个人构建缓存和 dSYM 不属于本仓库。

## 界面图片、图标与音效

原项目中部分素材来自 SwiftUI-WeChat 等开源项目，另有部分微信图标、聊天气泡、桌面替代图标和音效从微信 iOS／Android 安装包提取；Telegram 专用图形也有上游客户端来源。此次整理保留现有运行时素材，没有收录解包后的完整 App、APK、参考工程或开发期素材备份。

从商业 App 提取素材的做法本身不构成开源授权。根目录 GPL 许可及 WeUI／SwiftUI-WeChat 的许可不自动覆盖微信原始素材。当前仓库未附这些提取素材的单独授权证明；公开分发或进一步发布 App 前，需要核实相应授权或替换为可分发素材。

README 截图来自应用的 Debug 合成数据模式，只展示本地演示账号与消息。
