# WechatOpenSDK（随仓库提供）

- 版本：2.0.4（取自 CocoaPods `WechatOpenSDK` 2.0.4）
- `libWechatOpenSDK.a` 已用 `lipo -thin arm64` 瘦身，**只有真机 arm64**。模拟器不链接它：工程里 `OTHER_LDFLAGS[sdk=iphonesimulator*]` 不带 `-lWechatOpenSDK`，代码里微信分支都包在 `#if !targetEnvironment(simulator)`。
- 头文件由 `HTZNext/HTZNext-Bridging-Header.h` 引入，搜索路径是 `$(SRCROOT)/Vendor/WechatOpenSDK`。
- HTZNext 不再依赖 `htz/Pods`，真机编译不用先 `pod install`。

## 升级 SDK
1. 取新版 `libWechatOpenSDK.a` 和三个头文件（`WXApi.h`、`WXApiObject.h`、`WechatAuthSDK.h`）。
2. `lipo <新版.a> -thin arm64 -output libWechatOpenSDK.a`（若是 fat 库）。
3. 覆盖本目录文件，改上面的版本号，真机编译并跑一次微信登录、分享。
