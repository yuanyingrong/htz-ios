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

> 2026-12-06 外网探测：`POST http://app.htzchina.org:9100/post/login/apple` 与善本若干路由已回 `20100 token invalid`（路由在）；`http://android.neixinchan.com/tenyears/` 回 200。本机无 `39.105.174.143` SSH 密钥，**不能代发生产**。

- [x] 现网已能打到 Apple 登录路由（坏 token → `20100`）；完整 `HTZ_APPLE_*` / 真机登录仍待确认
- [ ] 确认生产已加载 `HTZ_APPLE_*`（见 `~/Desktop/htz-apple-deploy/`），并用真机走一遍 Apple 登录 / 注销
- [ ] 确认生产 `api-server` + `storage-server` 已是含善本缩略图/注销清文件的版本（`feature/shanben` ≥ `39119b8`）
- [ ] 确认善本 H5 已是当前 `TenYeas-Vue` `feature/shanben`（必要时再跑 `deploy.sh`）
- [ ] 确认 Apache 已加 `/main-admin/` → `:9200`（现网曾 404）
- [ ] 真机：善本三个页签、选图/拍照  
  完整步骤见 `~/Desktop/htz-apple-deploy/DEPLOY_SHANBEN.md`

## 2. Universal Link / 微信（**运维专人**）

- [x] 仓库 `sutra/cert-server/apple-app-site-association` 已改为含  
      `QCGC77U855.cn.org.htz`（旧版）+ `QCGC77U855.cn.org.htz.next.HTZNext`（新版）→ 已推 Gitee `feature/shanben` @ `39119b8`
- [ ] **生产 cert-server 发布该文件**（现网仍是旧 `"appID":"cn.org.htz"`）— 交给运维
- [ ] 真机确认微信分享 / Universal Link 能回跳新包（发完后再验）

### 给运维的最短说明
请在生产更新 `cert-server` 的 `apple-app-site-association`（或整发 cert-server），使  
`https://app.neixinchan.com:9500/apple-app-site-association` 含：
- `QCGC77U855.cn.org.htz`
- `QCGC77U855.cn.org.htz.next.HTZNext`  
代码在 Gitee `htzchina/sutra` 分支 `feature/shanben`，提交 `39119b8`。  
后端 / Apple 环境变量 / storage-server / 善本 H5 / `/main-admin` 反代若尚未按  
`~/Desktop/htz-apple-deploy/DEPLOY_APPLE_LOGIN.md` 与 `DEPLOY_SHANBEN.md` 部署，也一并请运维确认。

## 3. 开发者后台 & App Store Connect ← **当前可做**

- [ ] App ID 能力：Sign in with Apple、App Groups、Associated Domains
- [ ] App Group：`group.cn.org.htz.next.HTZNext`（主 App + 小组件）
- [ ] ASC 已建 App（Bundle 与上一致）
- [ ] 隐私问卷与真实收集一致（手机号 / 微信 / Apple / 头像等）
- [ ] 出口合规与 plist 一致（不使用非豁免加密）

### 3A. Apple Developer（[developer.apple.com](https://developer.apple.com)）点击路径

用公司账号（Team `QCGC77U855`）登录。

1. **Identifiers → App IDs**
   - 找到或新建 **`cn.org.htz.next.HTZNext`**（App）
   - Capabilities 勾选并配置：
     - **Sign In with Apple** → Enable（默认即可）
     - **App Groups** → Configure → 勾选 / 新建 `group.cn.org.htz.next.HTZNext`
     - **Associated Domains** → Enable
   - 找到或新建 **`cn.org.htz.next.HTZNext.widgets`**（App Extension）
   - 至少打开 **App Groups**，勾选同一个 `group.cn.org.htz.next.HTZNext`
2. **Identifiers → App Groups**
   - 确认存在 `group.cn.org.htz.next.HTZNext`
3. （可选核对）**Keys**：Sign in with Apple 用的 Key `48V5U2Q9Y4` 已在运维手册里；App 侧不必再配 Key。

### 3B. App Store Connect（[appstoreconnect.apple.com](https://appstoreconnect.apple.com)）

1. **我的 App → + → 新建 App**
   - 平台：iOS
   - 名称：按上架文案（可先用「黄庭禅」或公司约定名）
   - 语言：简体中文
   - Bundle ID：选 **`cn.org.htz.next.HTZNext`**
   - SKU：自定义唯一字符串（如 `htz-next-ios`）
   - 用户访问权限：完整访问
2. **App 隐私 → 编辑**
   - 按实际勾选收集类型（至少会涉及：联系信息/手机号、用户 ID、姓名/头像若上传、产品交互等）
   - 用途写「App 功能」「账号管理」等，与登录 / 善本 / 反馈一致
   - 工程里 `PrivacyInfo.xcprivacy` 目前「收集数据类型」为空；问卷不要填「不收集」这类与登录矛盾的说法
3. **App 信息 / 价格**先填到能存即可；外测不要求完整商店页。
4. 上传构建后会出现出口合规问题：选 **否**（与 `ITSAppUsesNonExemptEncryption=false` 一致），或按 ASC 提示用 plist 自动回答。

## 4. 签名上传

- [ ] 公司团队签 Release Archive（主 App + Widgets）
- [ ] 真机装签名包冒烟：登录、播放、分享、日课、小组件
- [ ] 上传到 ASC；处理任何 entitlements / 能力报错
- [ ] 构建处理完成（Processing → Ready to Test）

### 4A. Xcode Archive（本机工程已核对）

工程现状：`CODE_SIGN_STYLE=Automatic`，主 App / Widgets Team 均为 **`QCGC77U855`**，版本 **`2.1.0 (1)`**。

1. `open HTZNext/HTZNext.xcodeproj`，左上 Scheme 选 **HTZNext**，目的地选 **Any iOS Device (arm64)**（不要选模拟器）。
2. Target **HTZNext** / **HTZNextWidgets** → Signing & Capabilities：
   - Team = 公司团队（`QCGC77U855`）
   - 应自动出现：Sign in with Apple、App Groups、Associated Domains（主 App）；Widgets 有 App Groups
   - 若能力缺失：点 + Capability 补上，并与后台 Identifier 对齐
3. 第一次上传可用 build `1`；之后 Product 不必改 Marketing，只把 **Current Project Version** +1。
4. **Product → Archive**，等 Organizer 出现档案。
5. **Distribute App → App Store Connect → Upload**  
   - 勾选 Automatically manage signing  
   - 上传成功后到 ASC → TestFlight 等处理完成（常见 10–30 分钟）
6. 若报错常见处理：
   - Bundle / App Group 不匹配 → 回 §3A
   - 微信 SDK 仅 arm64：Archive 用真机/Generic iOS Device，不要用模拟器 Archive
   - Associated Domains / Apple 登录 entitlement 红字 → 账号是否在公司 Team、是否有权限创建证书

### 4B. 上传后在 ASC

1. TestFlight → iOS 构建出现后补 **测试信息**（做什么、账号；日课默认开，可在系统设置关闭）。
2. 先可加内部测试员验证；再走 **External Testing**（要 Beta 审核）。

## 5. Beta 审核与外测

- [ ] 准备测试账号 + 审核说明（日课默认开；善本在 H5；如何登录；**App 内不售卖，仅展示免费与已购内容**）
- [ ] 提交 External Testing → 等 Beta App Review
- [ ] 建外测组或公开链接；邀请测试人

审核说明可加一句：内容在其他平台购买后，使用同一账号（建议绑定手机号）登录本 App 即可收听；本 App 无价格、无应用内购买、无第三方支付页。

## 6. 外测前冒烟（签名生产包）

- [ ] 手机号 / 微信 / Apple 登录
- [ ] 注销账号（依赖生产 Apple 配置）
- [ ] 播放与后台音频
- [ ] 日课开关、宽两秒提醒、小组件 +1
- [ ] 善本：选图 / 拍照 / 提醒
- [ ] 确认包未带 Debug `HTZ_API_MAIN`

## 可后置（不挡开外测）

- Siri 短语、善本微信卡片文案、安卓打卡入口、社区/导出、ATS 从 `NSAllowsArbitraryLoads` 收成域名例外（正式上架再收紧）
