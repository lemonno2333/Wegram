<p align="center">
  <img src="Wegram/Assets.xcassets/AppIcon.appiconset/AppIcon.png" width="88" alt="Wegram app icon">
</p>

<h1 align="center">Wegram</h1>

<p align="center">微信风格的界面，Telegram 的聊天体验。<br>使用 SwiftUI、UIKit 与 TDLib 构建的第三方 iOS 客户端。</p>

<p align="center">
  <img src="https://img.shields.io/badge/iOS-17%2B-111111?logo=apple" alt="iOS 17 and later">
  <img src="https://img.shields.io/badge/Swift-5-F05138?logo=swift&logoColor=white" alt="Swift 5">
  <img src="https://img.shields.io/badge/UI-SwiftUI%20%2B%20UIKit-07C160" alt="SwiftUI and UIKit">
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-GPL--3.0-blue" alt="GPL-3.0 license"></a>
</p>

## 界面预览

以下选自项目既有的 Debug 模拟器演示记录，使用合成账号、群组和消息，不包含真实用户的聊天记录。界面细节以当前构建为准。

<table>
  <tr>
    <td align="center"><img src="docs/screenshots/chats.png" width="260" alt="会话列表与文件夹"><br>会话与文件夹</td>
    <td align="center"><img src="docs/screenshots/chat.png" width="260" alt="群组聊天与合成图片消息"><br>群组与图片</td>
    <td align="center"><img src="docs/screenshots/attachments.png" width="260" alt="聊天中的多媒体附件面板"><br>多媒体消息</td>
  </tr>
</table>

## 项目特点

- 微信式四栏导航、会话列表、聊天气泡、输入栏和深浅色外观。
- 基于 TDLib 的多账号、私聊、群组、频道、论坛话题与秘密聊天。
- 图片、视频、语音、贴纸、消息回应、引用回复和富文本输入。
- 媒体编辑、下载管理、动态、Mini Apps 与应用内浏览器。
- 一对一语音／视频通话、应用内通知与通知服务扩展。

项目仍在开发中。通话质量、真实账号登录、APNs 推送及其他服务端能力需要使用构建者自己的账号和设备验证；仓库构建与预览不代表所有功能已完成端到端验收。分享扩展保留为独立 target，目前未嵌入主 App。

## 快速构建

### 环境

| 项目 | 要求 |
| --- | --- |
| Mac | Apple Silicon；通话库的模拟器切片仅支持 arm64 |
| Xcode | 本次验证使用 Xcode 27.1，需安装 iOS SDK 与模拟器运行时 |
| XcodeGen | 本次验证使用 2.46.0，安装方式：`brew install xcodegen` |
| 系统 | App 最低支持 iOS 17.0 |
| 网络 | 首次构建需要从 GitHub／Google 下载 Swift Package 与二进制 SDK |

在终端执行：

```sh
git clone https://github.com/lemonno2333/Wegram.git
cd Wegram
bash Scripts/setup.sh
open Wegram.xcodeproj
```

在 Xcode 中选择 **Wegram** scheme 和一个 iPhone 模拟器，点击 Run。初始化脚本会创建被 Git 忽略的 `Config/Secrets.xcconfig`，并根据 `project.yml` 生成工程。无需拉取完整 Telegram-iOS，也无需 Git submodule 或 Git LFS。

不填 Telegram 凭据也可以编译、启动和运行 Debug 演示；正常连接 Telegram 时，登录页会要求输入自己的 API ID 与 API Hash。

命令行构建：

```sh
xcodebuild \
  -project Wegram.xcodeproj \
  -scheme Wegram \
  -configuration Debug \
  -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath build/WegramDerivedData \
  CODE_SIGNING_ALLOWED=NO build
```

`project.yml` 是工程配置来源。调整 target、依赖或资源后，执行 `xcodegen generate`，并提交生成的共享工程文件。TDLib 固定到已使用的 Git revision，其余远程依赖也保留在 `Package.resolved` 中。

### Telegram API 凭据

通过 [Telegram API development tools](https://my.telegram.org/apps) 为自己的应用申请 `api_id` 和 `api_hash`；流程见 [Telegram 官方文档](https://core.telegram.org/api/obtaining_api_id)。这是客户端 API 配置，不是 Bot Token。

可在登录页输入，也可仅在本机的 `Config/Secrets.xcconfig` 中设置：

```xcconfig
WEGRAM_API_ID =
WEGRAM_API_HASH =
```

将空值替换为自己的配置即可。公开仓库只保留空白示例，不提供任何共享凭据。构建时注入的值会进入本机产物的 Info.plist，因此带有个人配置的 App、IPA、Archive 和日志也不应上传到源码仓库。

### 真机签名

在同一个本地配置文件中填写自己的团队与唯一 Bundle ID：

```xcconfig
DEVELOPMENT_TEAM = YOUR_TEAM_ID
WEGRAM_BUNDLE_ID = org.yourname.wegram
WEGRAM_APP_GROUP = group.$(WEGRAM_BUNDLE_ID)
```

主 App、通知服务与分享扩展的标识符会自动派生，共享 App Group 也会同步到 entitlements 和运行时代码。随后执行 `xcodegen generate`，在 Apple Developer／Xcode 为 App 与扩展配置对应的 App Groups、Push Notifications 等能力。能否签名及接收推送取决于自己的开发者账号和配置；模拟器构建无需签名。

### 无账号预览

Debug 构建支持合成数据模式。在 Xcode 的 **Edit Scheme → Run → Arguments Passed On Launch** 添加：

```text
-WegramPreview
-WegramPreviewFolders
```

安装到已启动的模拟器后，也可以执行：

```sh
# 使用自定义 Bundle ID 时，替换下面的 org.example.wegram。
xcrun simctl launch booted org.example.wegram -WegramPreview -WegramPreviewFolders
xcrun simctl terminate booted org.example.wegram
xcrun simctl launch booted org.example.wegram -WegramPreview -WegramPreviewChat group
```

预览通过现有解析与界面代码呈现本地合成消息，不登录真实账号。`-WegramPreview` 仅在 Debug 中有效。

## 目录

```text
Wegram/                App 源码、图标与运行时资源
NotificationService/   通知服务扩展
ShareExtension/        分享扩展源码（尚未嵌入）
WegramTests/           单元与集成测试
WegramUITests/         合成数据界面测试
Config/                共享构建配置与空白凭据示例
Sources/               原生解码封装、独立数据库验证程序
Vendor/                原生库、RLottie 源码与 Web 通话构建源码
Scripts/               初始化、原生库构建和上传前检查
docs/screenshots/      README 的应用截图
project.yml            XcodeGen 工程配置
Wegram.xcodeproj/      已生成、可直接打开的共享工程
```

普通构建直接使用随仓库提供的 OpusBinding、VideoStickerDecoder 和 TgVoipDynamic。前两者的重建说明见各自 `Vendor/` 下的 README；Web 通话资源可在 `Vendor/TelegramWebCalls` 执行 `npm ci && npm run build` 重建。Node.js 只用于重建该资源，普通 iOS 构建不需要。

通话动态库沿用现有预编译产物，没有附带庞大的原始静态输入与 dSYM。普通编译和 Archive 可以继续进行，缺少通话库 dSYM 时会显示警告，无法提供该库的源码级崩溃符号。它的完整来源、许可证归集与从源码重建仍有缺口，详见 [第三方说明](THIRD_PARTY_NOTICES.md)。

## 测试与上传前检查

```sh
python3 Scripts/check-release.py --self-test
python3 Scripts/check-release.py

# 本次整理使用的定向回归；替换为本机可用的模拟器名称。
xcodebuild test \
  -project Wegram.xcodeproj \
  -scheme Wegram \
  -destination 'platform=iOS Simulator,name=iPhone Duo' \
  -derivedDataPath build/WegramDerivedData \
  -only-testing:WegramTests/NativeLibraryIntegrationTests \
  -only-testing:WegramTests/NotificationAvatarTests \
  -only-testing:WegramTests/GramTransferTests \
  CODE_SIGNING_ALLOWED=NO
```

移除 `-only-testing` 参数可运行完整测试集。本次整理的检查范围和结果见 [验证记录](docs/VALIDATION.md)。

上传检查覆盖 Git 可收录的已跟踪与未跟踪文件，检查常见 Token、完整私钥、填入值的 Telegram 构建配置、个人文件和超过 100 MiB 的单文件；只报告文件路径和问题类型，不打印凭据。它不能替代对任意敏感内容的人工审查。

`.gitignore` 已排除本地 Secrets、签名证书、描述文件、账号数据库、构建缓存、个人 Xcode 状态和包管理缓存。不要使用 `git add -f` 绕过这些规则。

### 上传到 GitHub

请把本目录本身作为仓库根目录。使用 GitHub Desktop 添加本地仓库，或在运行上述检查后通过 Git 提交和推送。不要上传包含个人工作资料的外层目录。

通话库的两个切片各约 60 MiB，单文件小于 GitHub 的 100 MiB Git 限制，但超过网页上传的 25 MiB 限制，因此请用 Git／GitHub Desktop 推送（见 [GitHub 文件大小说明](https://docs.github.com/en/repositories/working-with-files/managing-large-files/about-large-files-on-github)）。仓库不需要 LFS；首次创建远程仓库时留空 README／许可文件，可避免与本地内容冲突。

## 许可与致谢

项目源码沿用 [GPL-3.0](LICENSE)。第三方组件遵循各自许可，相关声明见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)、[SwiftUI-WeChat 许可](LICENSE-SwiftUI-WeChat.txt) 和 [WeUI 许可](LICENSE-WeUI.txt)。

感谢 Telegram / TDLib、Swiftgram、rlottie、Xiph.Org、FFmpeg、libvpx、Telegram Web A、WeUI 与 SwiftUI-WeChat。微信品牌、图标和原始提取素材的权利属于各自权利人，不因本仓库的 GPL 许可而改变；现有素材的授权状态及通话预编译库的来源缺口见第三方说明。

Wegram 是第三方实验项目，与 Telegram、微信及腾讯没有隶属或背书关系。
