# macOS distribution preparation

Both targets use **1.1.0 (34)**. The GitHub preview uses `com.ch563.oralo.mac.dev` with local storage. The Mac App Store configuration uses `com.ch563.oralo` and supports opt-in iCloud sync with iPhone and iPad. Keep signing credentials and profiles outside the repository.

## Mac App Store / TestFlight

`Configurations/AppStore.xcconfig` selects the shared iOS/macOS bundle ID, store version/build, manual signing, both CPU architectures, and the non-exempt-encryption declaration. It includes `Distribution.xcconfig` and keeps the sandbox, hardened runtime and current microphone/file permissions. Normal local builds do not load this configuration.

Before archiving, supply the correct developer team, a valid Mac App Store application signing identity and an installed Mac App Store provisioning profile. Export also needs a Mac Installer Distribution identity. Private keys, passwords, profiles and archives must stay outside this repository. Use the same `com.ch563.oralo` App Store Connect record; do not create a separate paid Mac app for universal purchase.

With signing already configured on your machine:

```sh
asc xcode archive \
  --project OraloMac.xcodeproj --scheme OraloMac --configuration Release \
  --archive-path /tmp/OraloMac-Store.xcarchive \
  --xcodebuild-flag=-destination --xcodebuild-flag=generic/platform=macOS \
  --xcodebuild-flag=-xcconfig --xcodebuild-flag=Configurations/AppStore.xcconfig \
  --xcodebuild-flag=ORALO_TEAM_ID=YOURTEAMID \
  --xcodebuild-flag=ORALO_SIGNING_IDENTITY=YOUR_CERTIFICATE_SHA1 \
  --xcodebuild-flag="ORALO_PROFILE_NAME=Your Mac App Store Profile"
```

Export an App Store Connect PKG using manual signing and the matching application/installer identities, then upload to the **MAC_OS** platform. Use the internal TestFlight group for manual acceptance. Uploading is separate from App Store review and release.

The store bundle has a different sandbox from the GitHub preview. It does not silently read or migrate preview scripts or preferences. To transfer a script, explicitly export/import its plain text; that format does not include pronunciation annotations or review history. Universal purchase shares the store entitlement, not on-device script storage.

## 商店版与预览版

商店版和预览版的版本号均为 1.1.0（34）。商店版使用 `com.ch563.oralo`，可选择开启 iCloud 同步。GitHub 预览版使用 `com.ch563.oralo.mac.dev`，稿库仅保存在本机。两个版本可通过纯文本文件手动转移讲稿，纯文本不含注音和复盘记录。

## Preview DMG

Package the default Release configuration without a distribution xcconfig. The resulting **Oralo Preview.app** runs on Apple silicon and Intel Macs with macOS 15 or later and has an ad-hoc signature without notarization. Confirm the source and checksum before opening. See [Apple’s instructions](https://support.apple.com/102445). Keep Gatekeeper enabled.

The compact 620 × 440-point cream/indigo installer contains only real draggable app and Applications icons, a drag arrow and centered bilingual instructions. Its background fills the content area, with no Read Me icon or overflow scrollbars. Retina artwork and layout are generated from source. Release builds keep debug symbols in a separate dSYM and strip them from the installed executable. The helper rejects local home-directory paths and credential patterns in the app before packaging. It verifies the input signature, both executable architectures, the disk image, the packaged app signature and the destination link; it emits a SHA-256 file. It does not launch the app, run app tests, sign with another team’s identity, notarize or upload.

With Python 3.10+ and Xcode available, run from this directory (choose new temporary output paths):

```sh
xcodebuild -project OraloMac.xcodeproj -scheme OraloMac \
  -configuration Release -destination 'generic/platform=macOS' \
  -derivedDataPath /tmp/Oralo-Universal \
  ONLY_ACTIVE_ARCH=NO 'ARCHS=arm64 x86_64' build
python3 -m venv /tmp/Oralo-DMG-Tools
/tmp/Oralo-DMG-Tools/bin/python -m pip install dmgbuild==1.6.7
/tmp/Oralo-DMG-Tools/bin/python scripts/package_test_dmg.py \
  --app /tmp/Oralo-Universal/Build/Products/Release/Oralo.app \
  --output-dir /tmp/Oralo-DMG-Delivery
```

Use dmgbuild 1.6.7 or newer: earlier versions write a background bookmark that [does not display correctly on macOS Tahoe 26.2+](https://github.com/dmgbuild/dmgbuild/pull/275). The script refuses to overwrite a DMG. Packaging a universal executable is not evidence of runtime acceptance on Intel or older macOS; those remain manual hardware checks.

## 预览版安装包

预览包使用临时签名，尚未公证。校验下载来源和校验和后，将 Oralo Preview.app 拖入「应用程序」。它与商店版 Oralo.app 文件名不同，旧预览版与新预览版则共用本机稿库。请退出旧预览版，备份重要稿件后再升级。

## Decide before distribution

- **Mac App Store**: Oralo uses the existing iOS app record and `com.ch563.oralo` for universal purchase. Use the opt-in store configuration above; signing and provisioning must belong to the same developer team.
- **Direct distribution**: choose a distribution identifier and Developer ID signing. Keep app sandbox, audio-input and user-selected read/write entitlements. Direct distribution needs its own purchase/update delivery decision; none is implemented here.

For another team’s distribution build, set up your own iCloud container and push entitlements or explicitly select `Configurations/OraloMac.entitlements` and clear `ORALO_CLOUD_CONTAINER` and `ORALO_ICLOUD_ENVIRONMENT`. The public DMG uses the local configuration above.

## Archive configuration

`Configurations/Distribution.xcconfig` is opt-in. The normal local build never loads it. With the selected identity/profiles installed in Keychain, invoke:

```sh
ORALO_TEAM_ID=YOURTEAMID ORALO_BUNDLE_ID=com.example.chosenidentifier \
  scripts/archive_distribution.sh developer-id /absolute/output/Oralo.xcarchive
```

Use `mac-app-store` for a store archive. The script refuses missing IDs, the local dev identifier and an existing output archive. It performs an archive build only; it does not enable automatic account/provisioning changes, export, notarize, upload or submit. Credentials belong in Keychain or environment configuration, never this repository.

After manual acceptance, use Xcode Organizer for the selected distribution route. Direct distribution additionally requires successful notarization, stapling and Gatekeeper verification on a clean Mac. Store distribution needs the final app record, metadata, privacy answers, screenshots and review notes. Complete store metadata and manual acceptance before requesting App Review. Platform setup and TestFlight upload are separate from App Review approval.

## Prepared in this candidate

- macOS 15 deployment target; guarded macOS 26 speech and Liquid Glass APIs.
- Local and distribution identifiers separated; Release builds use hardened runtime and sandbox.
- Only microphone and user-selected file read/write access. Export is via the native Save panel. No camera, screen-recording or Accessibility entitlement is added.
- Microphone and speech permission descriptions in English, Simplified and Traditional Chinese, Japanese and Korean.
- Privacy manifest declares app-only preferences and elapsed-time timers (`35F9.1`); see [Apple’s reason definitions](https://developer.apple.com/documentation/bundleresources/app-privacy-configuration/nsprivacyaccessedapitypes/nsprivacyaccessedapitypereasons). No boot-time value is included in support details.
- Local-data disclosure, support/GitHub links and MIT/dictionary licenses included.
- No account, advertising, analytics, raw audio storage or full-transcript archive.

See [Apple’s privacy manifest documentation](https://developer.apple.com/documentation/bundleresources/privacy-manifest-files) when checking the final distribution archive. Build success is not a claim of signing, notarization or App Review acceptance.

## 人工发布前确认

分发前检查安装包签名、设备兼容性及稿库升级。归档脚本本身不上传、不公证、不提交审核。
