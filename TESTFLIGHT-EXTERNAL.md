# TestFlight 外部测试清单

目标：`cn.org.htz.next.HTZNext`（2.1.0）开外测。外测需过 **Beta App Review**。

## 0. 版本（仓库现状）

- [x] Marketing：`2.1.0`
- [ ] Build（`CURRENT_PROJECT_VERSION`）：现为 `1`；**每次上传前 +1**
- [x] 主 App / 小组件 Bundle：`cn.org.htz.next.HTZNext` / `.widgets`
- [x] Team：`QCGC77U855`
- [x] `PrivacyInfo.xcprivacy`、`ITSAppUsesNonExemptEncryption=false`
- [x] 相机 / 相册用途说明已写

## 1. 生产后端与 H5（外测用户打生产）

- [ ] 部署 `sutra` `api-server`（含 Apple 登录/注销；以 `feature/shanben` 为准，见 `~/Desktop/htz-apple-deploy/DEPLOY_APPLE_LOGIN.md`）
- [ ] 配置 `HTZ_APPLE_TEAM_ID` / `KEY_ID` / `P8_PATH` / `BUNDLE_ID`
- [ ] 部署 `storage-server`（善本图片 / 注销清文件）
- [ ] 部署善本 H5：`TenYeas-Vue` `deploy.sh`
- [ ] 验证：`POST /post/login/apple` 坏 token 回 `20100`；善本三个页签可开

## 2. Universal Link / 微信

- [x] 仓库 `sutra/cert-server/apple-app-site-association` 已改为含  
      `QCGC77U855.cn.org.htz`（旧版）+ `QCGC77U855.cn.org.htz.next.HTZNext`（新版）
- [ ] **生产 cert-server 发布该文件**（`https://app.neixinchan.com:9500/.well-known/apple-app-site-association` 或现网等价路径）
- [ ] 真机确认微信分享 / Universal Link 能回跳新包

## 3. 开发者后台 & App Store Connect

- [ ] App ID 能力：Sign in with Apple、App Groups、Associated Domains
- [ ] App Group：`group.cn.org.htz.next.HTZNext`（主 App + 小组件）
- [ ] ASC 已建 App（Bundle 与上一致）
- [ ] 隐私问卷与真实收集一致（手机号 / 微信 / Apple / 头像等）
- [ ] 出口合规与 plist 一致（不使用非豁免加密）

## 4. 签名上传

- [ ] 公司团队签 Release Archive（主 App + Widgets）
- [ ] 真机装签名包冒烟：登录、播放、分享、日课、小组件
- [ ] 上传到 ASC；处理任何 entitlements / 能力报错
- [ ] 构建处理完成（Processing → Ready to Test）

## 5. Beta 审核与外测

- [ ] 准备测试账号 + 审核说明（日课默认关；善本在 H5；如何登录）
- [ ] 提交 External Testing → 等 Beta App Review
- [ ] 建外测组或公开链接；邀请测试人

## 6. 外测前冒烟（签名生产包）

- [ ] 手机号 / 微信 / Apple 登录
- [ ] 注销账号（依赖生产 Apple 配置）
- [ ] 播放与后台音频
- [ ] 日课开关、宽两秒提醒、小组件 +1
- [ ] 善本：选图 / 拍照 / 提醒
- [ ] 确认包未带 Debug `HTZ_API_MAIN`

## 可后置（不挡开外测）

- Siri 短语、善本微信卡片文案、安卓打卡入口、社区/导出、ATS 从 `NSAllowsArbitraryLoads` 收成域名例外（正式上架再收紧）
