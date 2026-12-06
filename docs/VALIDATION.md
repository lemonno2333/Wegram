# 仓库整理验证

日期：2026-12-06（Asia/Taipei）。环境：Apple Silicon、Xcode 27.1、XcodeGen 2.46.0、iOS 27.1 模拟器。

## 构建

- 在独立仓库目录中生成工程，成功解析固定版本的远程 Swift Package。
- Debug 模拟器构建通过；最终构建没有 `Config/Secrets.xcconfig`，API ID 与 API Hash 均为空。
- 已检查构建后的 Info.plist：主 App 使用 `org.example.wegram`，通知扩展使用派生标识符，二者读取相同的 App Group。
- 工程没有外层工作目录的绝对路径，也不依赖完整 Telegram-iOS 目录、Git submodule、个人缓存或原始静态通话归档。

## 定向回归

执行 README 中列出的三个测试类：

| 测试类 | 数量 | 结果 |
| --- | ---: | --- |
| `NativeLibraryIntegrationTests` | 1 | 通过；检查动态通话库加载及私有第三方符号隔离 |
| `NotificationAvatarTests` | 12 | 11 通过，1 跳过 |
| `GramTransferTests` | 6 | 通过；使用合成转账消息 |
| 合计 | 19 | 18 通过，1 跳过，0 失败 |

跳过项为文件保护属性验证，需要物理 iOS 设备。整理时修正了一个旧头像测试断言：现有代码在没有图片时生成首字母头像，旧断言却要求返回原通知对象；未因此修改通知业务逻辑。

没有执行完整测试集，也没有验证真机签名、Release Archive、真实账号登录、APNs、双账号通话或支付链路。

## 隐私与文件检查

- 逐文件检查原工作目录中的两项实际 Telegram API 凭据，新目录命中数为零；凭据内容没有写入检查脚本、文档或 Git 历史。
- `Scripts/check-release.py` 的自检与上传文件扫描均通过，未命中已配置的常见 Token、完整私钥、已填入的 API 构建配置、私密文件类型或超过 100 MiB 的单文件。
- 移除针对个人账号发送消息的旧 UI 测试；将三处演示／测试文案中的个人标识替换为通用文案。
- 仅保留空白配置模板；个人签名材料、账号数据库、构建目录、旧任务、解包参考 App、node_modules 与 Xcode 用户状态未收录。
- 整理阶段新建 `main` 分支，没有导入旧仓库的提交历史；本记录对应推送前的整理验证。公开仓库地址为 [lemonno2333/Wegram](https://github.com/lemonno2333/Wegram)。
- README 的本地链接和三张截图已检查；截图来自既有标准手机 Debug 演示，只含合成账号与消息。PNG EXIF 中仅有色彩空间与尺寸信息。

扫描覆盖已知格式及已识别的个人标识，不等同于识别所有可能的敏感内容。第三方素材授权和通话预编译库来源的现有缺口单列于 [第三方说明](../THIRD_PARTY_NOTICES.md)。
