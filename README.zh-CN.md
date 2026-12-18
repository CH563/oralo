<p align="center">
  <a href="https://oralo.fun/"><img src="docs/assets/logo.webp" width="96" height="96" alt="接着讲 Oralo 标志"></a>
</p>
<h1 align="center">接着讲 · Oralo</h1>
<p align="center"><strong>跟随你的 AI 提词器</strong></p>
<p align="center">抬头，自在地讲。低头，下一句还在。</p>
<p align="center">
  <a href="README.md">English</a> · 简体中文<br>
  <a href="https://oralo.fun/">官网</a> ·
  <a href="https://apps.apple.com/app/id6835449605">App Store</a> ·
  <a href="https://github.com/CH563/oralo/releases/tag/macos-v1.1.0-beta.34">Mac 预览版</a> ·
  <a href="docs/TECHNICAL.zh-CN.md">技术说明</a> ·
  <a href="docs/PRIVACY.zh-CN.md">隐私说明</a>
</p>
<p align="center">iPhone 与 iPad · iOS 18+ · Mac 预览版 · macOS 15+ · MIT 开源</p>

接着讲是一款面向现场分享、工作汇报和视频创作的开源提词器。它跟随你的语速，在停顿或自由发挥时保留位置，帮助你重新接回原稿。提前准备难读的字词，开讲时把注意力留给听众。

<p align="center">
  <a href="docs/assets/screenshots-zh-CN.webp"><img src="docs/assets/screenshots-zh-CN.webp" width="1200" alt="接着讲商店截图：语音跟随、自由发挥后接稿、拼音和音标、画中画小窗及镜像提词"></a>
</p>

## macOS 预览版

[下载 Mac 预览版 1.1.0（34）](https://github.com/CH563/oralo/releases/download/macos-v1.1.0-beta.34/Oralo-1.1.0-34-Universal-TEST.dmg) · [版本说明和 SHA-256 校验文件](https://github.com/CH563/oralo/releases/tag/macos-v1.1.0-beta.34) · [Mac 源码与构建指南](oralo-macos/README.md)

试听时，演讲面板会随朗读高亮、滚动，不开启麦克风。语音跟随支持中、英、日、韩四种语言。滚动和编辑时，界面会为正文腾出更多空间。稿库支持批量选择，悬浮提词窗可以放到摄像头附近。

**macOS 15 及以上 · Apple 芯片和 Intel 通用 · 临时签名，未经公证。** 将 **Oralo Preview.app** 拖入「应用程序」。如果系统拦截首次启动，确认来源可信后可参考 [Apple 的操作指引](https://support.apple.com/102445)。

GitHub 预览版使用**本机稿库，不支持 iCloud 同步**，可以和 App Store 或 TestFlight 版共存。旧版 GitHub 用户请先退出旧预览版，备份重要稿件后再打开新版。两个预览版共用本机稿库，升级后请避免用旧版打开。

视频会议中请选择具体的 PPT 或浏览器窗口共享，并检查观众实际看到的预览。共享整个桌面或镜像投屏可能包含提词窗，透明度不会让窗口自动从共享画面中消失。顶部灯泡可打开使用教程。

## 按你的节奏讲

| 功能 | 带来的帮助 |
| --- | --- |
| **语音跟随** | 设备端识别、逐字高亮，让当前阅读行保持在屏幕中上区域。 |
| **自由发挥后接稿** | 根据新说出的内容寻找原稿中的明确位置；匹配不确定时停住，也可以点按原句接回。 |
| **读音辅助** | 在原文上方预览中文拼音、英文音标、日语读音或韩语罗马字。 |
| **跨 App 小窗** | iOS 使用系统画中画，Mac 使用原生悬浮窗；均可选择语音跟随或定速滚动。 |
| **镜像提词** | 正文和注音左右镜像，搭配镜面提词设备使用；操作按钮保持正常。 |
| **从备稿到复盘** | 纯文本导入、编辑保存、准备检查、排练、复盘，再回到原句修改。 |
| **预估演讲时长** | 显示稿件字数和预计用时，可调整估算语速；快速示例匹配 App 语言。 |
| **舒适阅读** | 横竖屏、iPad 布局、浅色与深色、无障碍标签，以及受支持系统上的原生液态玻璃控件。 |

界面支持简体中文、繁体中文、英语、日语和韩语。设备端识别能力取决于设备、语言和已安装的系统模型。画中画期间能否使用麦克风也取决于 iOS 和配合使用的 App。

## 本机存储与可选的 iCloud 同步

**无需注册 Oralo 账号，无广告或统计 SDK，不使用开发者运营的语音服务器。**

讲稿默认保存在本机。具备 CloudKit 权限的 1.1 版本可选择通过私人 iCloud 数据库，在 Mac、iPhone 和 iPad 间同步讲稿和注音。阅读偏好和排练记录保留在各自设备上。语音识别在设备端完成，不保存录音或完整识别文本。没有可用模型时仍可手动提词。

开启同步后删除讲稿，其他同步设备也会删除该稿。导出的文件和系统备份独立保留。首次使用部分系统语音和模型可能需要下载。

查看[完整数据处理说明](docs/PRIVACY.zh-CN.md)，也可以直接阅读[语音处理](oralo-ios/Oralo/Speech/)和[稿件存储](oralo-ios/Packages/OraloCore/Sources/OraloCore/ScriptLibraryRepository.swift)源码。

## 自行构建

### iPhone 与 iPad

已验证工具链为 **Xcode 27.1**，需要配套 iOS SDK 与模拟器运行时；最低部署系统为 **iOS 18.0**。`OraloCore` 使用 Swift tools 6.2 或以上。工程只依赖 Apple 系统框架和仓库内的本地 Swift 包，**无需 API Key 或后端配置**。

1. 在 Xcode 中打开 `oralo-ios/Oralo.xcodeproj`。
2. 选择 **Oralo** scheme 和一个 iPhone 或 iPad 模拟器，运行。
3. 真机运行请配置自己的团队及应用标识。按 [iOS 构建说明](oralo-ios/README.md#build-and-test) 关闭同步，或改用自己团队的 CloudKit 容器。

在仓库根目录运行：

```sh
xcodebuild -project oralo-ios/Oralo.xcodeproj \
  -scheme Oralo -configuration Debug \
  -destination 'generic/platform=iOS Simulator' \
  CODE_SIGNING_ALLOWED=NO build

swift test --package-path oralo-ios/Packages/OraloCore
```

工程结构与测试方式见 [iOS 开发指南](oralo-ios/README.md)。

### macOS

打开 `oralo-macos/OraloMac.xcodeproj`，选择 **OraloMac → My Mac** 后运行。默认使用本地临时签名，无需开发者账号、API Key 或服务器。请保留两个平台的目录，Mac 工程引用 `oralo-ios/Packages/OraloCore` 作为本地依赖。此次预览版使用 Xcode 27.1 构建。

```sh
xcodebuild -project oralo-macos/OraloMac.xcodeproj \
  -scheme OraloMac -configuration Release \
  -destination 'generic/platform=macOS' \
  ONLY_ACTIVE_ARCH=NO 'ARCHS=arm64 x86_64' build
```

可复现的 DMG 打包方式，以及正式发布所需的 Developer ID 签名、公证要求，见 [Mac 分发说明](oralo-macos/DISTRIBUTION.md)。

## 跟随是怎样实现的

Oralo 将设备端语音识别与本地文本对齐结合起来，并把“识别确认的位置”和“短距离的显示预测”分开处理。显示预测用于缓解识别回调延迟，不会把估算位置当成已经读过的内容。小窗复用同一套语音跟随流程。

[技术说明](docs/TECHNICAL.zh-CN.md)介绍了全文接稿、延迟补偿、逐字高亮、PiP 画面生成和音频会话协作，并链接到对应实现与测试。

## 反馈与参与

可通过 [GitHub Issues](https://github.com/CH563/oralo/issues)报告可复现的问题或提出建议，也可查看[支持页面](https://oralo.fun/support/?lang=zh)。请提供 iOS 或 macOS 版本、设备或芯片类型与复现步骤，使用示例文本代替私密讲稿，分享诊断信息前先检查内容。

修改语音跟随时，请补充或更新有针对性的核心测试，并说明真机验证情况。模拟器中的固定语音样例不能证明真实收音延迟或相机兼容性。

## 许可证

项目采用 [MIT 许可证](LICENSE)。第三方读音数据保留各自的许可和来源说明，见[读音数据来源](oralo-ios/Oralo/Pronunciation/Resources/Pronunciation-Credits.txt)。
