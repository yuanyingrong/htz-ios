# 黄庭书院 App Store 上架准备清单

> 范围：上架包 **HTZStore**（scheme `HTZStore`，Bundle `cn.org.htz.next.HTZNext`）。整理日期：2026-12-26。  
> 内部全功能包是 scheme `HTZNext`（`cn.org.htz.next.HTZNext`），不上架。外测步骤另见 [`TESTFLIGHT-EXTERNAL.md`](../TESTFLIGHT-EXTERNAL.md)。  
> 内部包业务能力见 [`业务功能总览.md`](./业务功能总览.md)。上架包只含听、搜、收藏、下载、登录。

上架要同时备齐四块：**账号与主体**、**商店页材料**、**审核说明**、**工程与后端**。中国大陆上架还要 **ICP 备案**，若被认定为宗教类内容还要相应许可证。

建议顺序：先备公开 HTTPS 隐私政策 → 填 ASC 与隐私问卷 → 真机冒烟 → 截图文案 → 审核账号与备注 → 上传构建提交。中国区备案和宗教许可可以并行办。

---

## 0. 工程现状（提审前核对）

| 项 | 现状 |
|----|------|
| Scheme | `HTZStore` |
| 安装后显示名 | `黄庭书院` |
| 上架 Bundle | `cn.org.htz.next.HTZNext` |
| 内部 Bundle（不上架） | `cn.org.htz.next.HTZNext`（与上架包相同，按 Info.plist `HTZEdition` 区分） |
| 开发团队 | `QCGC77U855` |
| 设备 | iPhone + iPad（`TARGETED_DEVICE_FAMILY = "1,2"`） |
| 最低系统 | iOS 16 |
| 上架版本 | `MARKETING_VERSION = 2.1.03`，`CURRENT_PROJECT_VERSION = 5`（与内部包共用，每次上传前递增） |
| 小组件 / App Group | 上架包没有 |
| 旧包 Bundle | `cn.org.htz`（旧商店记录，不能被现在的包直接覆盖） |
| 图标 | 与 HTZNext 共用 `HTZNext/HTZNext/Assets.xcassets/AppIcon.appiconset/` |
| 后台模式 | `audio` |
| 出口合规 | `ITSAppUsesNonExemptEncryption = false` |
| ATS | 上架包 Info.plist **没有** `NSAllowsArbitraryLoads` |
| 隐私清单 | `HTZNext/HTZNext/PrivacyInfo.xcprivacy`：不追踪；已按登录、反馈、收听申报收集类型；声明了 UserDefaults、File Timestamp |
| 权限文案 | 相册：`用于更换头像，以及意见反馈中选择图片或视频`。上架包不使用相机 |
| 登录 | 微信（必须绑手机）、Apple（可跳过绑手机）、已绑定手机号 |
| 购买 | **App 内无购买、无价格、无第三方支付页** |
| 注销 | 系统设置 → 账号与安全 → 注销账号；申请后 7 天删除，期间登录可撤销 |
| App 内用户协议 / 隐私 / 帮助 | 包内 `StoreAgreement.html`、`StorePrivacy.html`、`StoreHelp.md` |
| 支持页 | 可用 `https://htz.org.cn/` |
| 生产 API | `https://htzclass.com/main-api/`、`https://htzclass.com/htz-api-pyservice/api/v1/` |

上架包在 App Store Connect 使用 `cn.org.htz.next.HTZNext` 对应的 App 记录，没有则新建；不能沿用旧包 `cn.org.htz`。提交审核时选择 `HTZStore` 构建。

登录页标题和功能帮助标题已改为「黄庭书院」，与桌面名一致。商店文案见 [`AppStore商店材料.md`](./AppStore商店材料.md)。

---

## 1. 账号与主体

- [ ] 付费 **Apple Developer Program**（公司账号，Team `QCGC77U855`）
- [ ] App Store Connect 已签 **付费应用协议**，税务与银行信息已填（免费 App 也要）
- [ ] Account Holder / Admin / App Manager 能登录 [App Store Connect](https://appstoreconnect.apple.com)
- [ ] 若上 **中国大陆**：公司中文名、统一社会信用代码与 D-U-N-S 一致
- [ ] 若上 **欧盟**：完成《数字服务法》（DSA）交易商声明，并准备对外展示的地址与联系方式

开发者后台能力（[developer.apple.com](https://developer.apple.com)，公司团队）：

- [ ] App ID `cn.org.htz.next.HTZNext` 已开：Sign in with Apple、Associated Domains
- [ ] 微信开放平台现有应用 `wx411fef9024bd3b5b` 已登记 Bundle `cn.org.htz.next.HTZNext` 和 Universal Link `https://htzclass.com/next/`
- [ ] `https://htzclass.com/.well-known/apple-app-site-association` 已部署（文件见 `docs/htzclass-universal-link/`）
- [ ] 日志后端已部署支持按 `channel` 区分上架包和内部包的强制升级接口

上架包 entitlements 包含 Sign in with Apple 和 Associated Domains（`applinks:htzclass.com`），不包含 App Groups，也不链接小组件。

---

## 2. 商店页材料

在 ASC：打开 `cn.org.htz.next.HTZNext` 对应的 App；尚未创建时用 **我的 App → + → 新建 App**。

| 字段 | 要求 | 本包建议 / 待办 |
|------|------|-----------------|
| 平台 | iOS | 含 iPad |
| 名称 | 2–30 字 | 与安装名一致：`黄庭书院`。中国区还要和 ICP 备案名一字不差 |
| 主要语言 | 商店页默认语言 | 简体中文 |
| Bundle ID | 上传后不可改 | `cn.org.htz.next.HTZNext` |
| SKU | 内部编号，创建后不可改 | 例如 `htz-store-ios` |
| 副标题 | ≤30 字 | 草稿已写：`经典音频收听与下载`。全文见 [`AppStore商店材料.md`](./AppStore商店材料.md) |
| 描述 | 只写上架包能打开的功能 | 草稿已写：经典收听、搜索、收藏、下载。不要写日课、善本、打卡、小组件、价格或「立即购买」 |
| 关键词 | 逗号分隔，有字数上限 | 草稿已写，见商店材料 |
| 宣传文本 | 可随时改，不必随版本 | 草稿已写，见商店材料 |
| 类别 | 主 / 次 | 建议：教育 / 图书 |
| 年龄分级 | 必填问卷 | 建议答法见商店材料；宗教或心灵主题按实际内容如实选 |
| 版权 | 内容授权说明 | 草稿：`2026 珠海内心文化传播有限公司`。提交前与 Apple 开发者主体核对 |
| 支持 URL | 必须能打开 | `https://htz.org.cn/` |
| 隐私政策 URL | **iOS 必填** | 可填 `https://htzclass.com/shanben/store-privacy.html`。内容与包内 `StorePrivacy.html` 一致。包内页不能代替这个 URL。现有 `https://htzclass.com/resources/privacy.html` 仍写支付和个性化推荐，不能用。这是临时地址；整站重发 `/shanben/` 时要保留这个文件 |
| 营销 URL | 可选 | 可用官网 |
| 图标 | 随构建上传，不在 ASC 单独传 | 已有 1024 图；深色 / 着色变体可后补 |

### 截图

格式 `.png` / `.jpg` / `.jpeg`，**不能有透明通道**。每档 1–10 张。必须展示 App 在用，不要只用启动页或登录页。截图必须来自上架包 `HTZStore`，不要用内部包带日课的画面。

本包支持 iPad，所以 **iPhone 和 iPad 都要交**。

| 档位 | 竖屏尺寸（像素） | 是否必交 |
|------|------------------|----------|
| iPhone 灵动岛中屏（iPhone 17 / 16 / 15 / 14 Pro 等） | `1206×2622` 或 `1179×2556` | **必交** |
| iPhone 灵动岛大屏（17 Pro Max / 16 Plus 等） | `1320×2868`、`1290×2796` 或 `1260×2736` | 建议交；不交时 ASC 可能仍要求 Face ID 大屏档 |
| iPhone Face ID 大屏（14 Plus / 11 Pro Max 等） | `1284×2778` 或 `1242×2688` | 未交灵动岛大屏档时必交 |
| iPad 13 英寸 | `2064×2752` 或 `2048×2732` | **本包必交**（支持 iPad） |

建议 4–6 张，覆盖：

- [ ] 首页（推荐 / 最近收听 / 学习统计）
- [ ] 专辑列表或播放页
- [ ] 搜索或收藏
- [ ] 我的或系统设置
- [ ] iPad 对应画面（可用同一套流程在 iPad 模拟器截）

预览视频可选。截图上不要出现价格、日课入口、其他平台商店标识，或与实际功能不符的文案。

### 商店文案

草稿已写在 [`AppStore商店材料.md`](./AppStore商店材料.md)，提审前贴进 ASC：

- [x] 副标题
- [x] 描述
- [x] 关键词
- [x] 宣传文本
- [x] 此版本新增内容（What’s New）
- [ ] 以上内容已贴进 App Store Connect

---

## 3. 审核员材料

审核员不登录就用不了主要功能，备注里必须给能用的账号。

- [ ] 长期有效的测试账号（手机号，或说明如何用 Apple 登录）
- [ ] 写清登录步骤：
  - 微信登录后**必须**绑定手机号
  - Apple 登录后绑定手机号**可以跳过**
  - 手机号登录只支持已经绑定过的号码
- [ ] 写清内容规则：**App 内无购买、无价格、无第三方支付页**。付费内容在其他平台购买后，用同一账号登录即可收听。未购且没有试听集的付费专辑不出现在书架；带试听的未购专辑只保留试听集
- [ ] 写清注销路径：系统设置 → 账号与安全 → 注销账号。申请后 7 天删除；期间重新登录可撤销
- [ ] 说明本包功能就是收听、搜索、收藏、下载。不要写日课、善本、小组件
- [ ] 写清照片用途：仅在更换头像，或在意见反馈中选择图片、视频时使用。上架包不使用相机

可直接贴进「审核备注」的草稿，与 [`AppStore商店材料.md`](./AppStore商店材料.md) 一致：

```text
本 App 需登录后使用。可用手机号验证码登录（请使用我们提供的测试账号），也可用「通过 Apple 登录」；Apple 登录后绑定手机号可跳过。微信登录在审核环境可能无法完成，请优先使用上述两种方式。

黄庭书院提供经典音频的收听、搜索、收藏和本机下载。App 内不提供购买，页面上没有价格，也没有第三方支付入口。部分专辑需在其他平台获得收听权限后，使用同一账号登录即可收听。未获得权限且没有试听集的专辑不会出现在书架中；带试听的专辑只保留试听集。

注销账号：我的 → 系统设置 → 账号与安全 → 注销账号。申请后 7 天内重新登录可撤销。

照片仅在更换头像，或在意见反馈中选择图片、视频时使用。
```

测试账号、验证码接收方式在提审前填进 ASC 的「App 审核信息」，不要写进公开商店页。

---

## 4. 隐私与合规

### 4.1 App 隐私问卷

ASC → **App 隐私**。按真实收集填写，**不要选「不收集数据」**。

至少会涉及：

| 类型 | 用途举例 |
|------|----------|
| 手机号 | 登录、绑手机、账号管理 |
| 微信昵称 / 头像 | 微信登录后写入资料（仅服务器还没有头像时） |
| Apple 登录标识 | 通过 Apple 登录 |
| 用户 ID | 账号、收藏、历史 |
| 设备信息 | 登录时上报 `device_id`、平台、设备名、App 版本；设备管理；收听时长上报 |
| 收听历史、收藏、播放进度、收听时长 | App 功能 |
| 搜索内容 | App 功能 |
| 头像（用户上传） | 个人资料 |
| 照片或视频 | 更换头像，以及意见反馈中的图片和视频 |
| 意见反馈内容 | 客服处理 |
| 意见反馈联系方式（选填） | 手机号、微信号或邮箱，方便回复 |

`PrivacyInfo.xcprivacy` 已按上述收集申报，且全部关联用户、不用于追踪、用途为 App 功能。ASC 问卷仍按当时页面勾选，追踪选「否」，与 `NSPrivacyTracking = false` 一致。不要选「不收集数据」。

上传构建后的出口合规：选 **否**（不使用非豁免加密），与 `ITSAppUsesNonExemptEncryption = false` 一致。

### 4.2 协议页

App 内已经打开包内 `StoreAgreement.html`、`StorePrivacy.html`，文案只写上架包能力。登录页的协议和隐私也走这两份包内页。ASC 的隐私政策 URL 填 `https://htzclass.com/shanben/store-privacy.html`，内容和包内页保持一致。

包内隐私政策已写明：照片用于更换头像，以及意见反馈中的图片和视频。上架包不使用相机。

包内协议和隐私政策的开发者已写成「珠海内心文化传播有限公司」，与官网页脚、本机 Apple Distribution 证书主体一致。应用名称仍是「黄庭书院」。提交前再核对 ASC 上的销售方名称。

### 4.3 权限说明

上架包已有：

- 相册：`用于更换头像，以及意见反馈中选择图片或视频`
- 不再声明相机权限

提审包确认：

- [ ] Release 的 `HTZStore` 不要带内部包那套善本相机 / 相册文案
- [ ] Release 包不要再弹出「调试模式下连接本机开发服务器」这类仅 Debug 需要的本地网络说明（上架 Debug 配置里仍有这项，Release 没有）
- [ ] 上架包保持默认 ATS；封面 / 歌词 / 音频依赖客户端把阿里云 OSS 的 `http` 签名地址升到 `https`

---

## 5. 工程与后端

正式包必须打生产环境，并先在真机冒烟。

### 5.1 构建

- [ ] Scheme `HTZStore`，目的地 **Any iOS Device (arm64)**，不要用模拟器 Archive
- [ ] `CURRENT_PROJECT_VERSION` 比上次上传更大
- [ ] 公司团队签名；微信 SDK 只在真机分支链接
- [ ] Release 包确认没有 Debug 环境变量 `HTZ_API_MAIN` / `HTZ_TEST_TOKEN` / `HTZ_TEST_UNIONID`
- [ ] 确认二进制没有链接 `QuickNotes` / `QuickNotesCore` / `AcademyNetwork`，也没有小组件
- [ ] 确认 entitlements 只有 Sign in with Apple

### 5.2 生产依赖

这些不部署，审核员会在登录、注销或媒体加载上失败：

- [ ] 生产已加载 Apple 登录配置，真机走通 Apple 登录和注销
- [ ] 微信开放平台已登记 `cn.org.htz.next.HTZNext`，真机登录能回到上架包
- [ ] 生产封面 / 音频 / 歌词签名地址能用 HTTPS 打开

### 5.3 真机冒烟（签名生产包）

- [ ] 手机号登录、Apple 登录、微信登录并绑手机
- [ ] 播放、后台音频、锁屏控制、歌词
- [ ] 封面出图
- [ ] 搜索、收藏、下载
- [ ] 意见反馈
- [ ] 设备管理
- [ ] 注销与撤销注销
- [ ] 用户协议、隐私政策、功能帮助打开的是包内上架文档

2026-12-26 已在 iPhone 11 装上架包并登录，封面缓存出图。歌词、Apple 登录、注销仍待目视确认。

---

## 6. 中国大陆额外材料

要在中国大陆 App Store 展示，还要：

- [ ] **这个 App 自己的 ICP 备案号**（末尾带 `A`，例如 `京ICP备…号-1A`）。网站备案号 `粤ICP备16036133号` 不能直接填
- [ ] 简体中文上架名、安装名 `黄庭书院`、备案名三者一致
- [ ] 在 ASC → App 信息 → **在中国大陆的供应情况** 填写备案号；页面若出现待确认项，要点确认
- [ ] 价格与销售范围勾选中国大陆

Apple 还要求：包含宗教内容的 App 提供国家宗教事务局颁发的 **《互联网宗教信息服务许可证》**，并上传许可证、授权书、营业执照、ICP 许可证等证明。黄庭禅有禅修和课程内容，是否按宗教类申报，需要法务先确认，再决定是否勾选中国大陆。

没有备案号时，仍可向其他地区提审；中国大陆店面不会展示，这本身不是拒审。备案周期按接入商和管局为准，宜尽早启动。

若只先上其他地区：在「价格与销售范围」里先不选中国大陆。

---

## 7. 提交流程

1. [x] ASC 公开隐私政策 URL 已上线：`https://htzclass.com/shanben/store-privacy.html`，内容和包内页一致
2. [ ] ASC 已建 App，商店文案、隐私问卷、年龄分级、支持 URL、隐私政策 URL 已填
3. [ ] iPhone（及 iPad）截图已上传
4. [ ] 审核联系人、测试账号、审核备注已填
5. [ ] 真机生产包冒烟通过
6. [ ] Xcode Archive → Distribute App → App Store Connect → Upload
7. [ ] 构建处理完成后，选中该构建，提交审核
8. [ ] 若上中国大陆：备案号已填并确认；宗教类材料已按法务结论准备

被拒后按拒信改对应项再提。常见会卡在：登录进不去、协议与 App 不符、隐私问卷与实际收集不符、截图不是 App 实机画面、iPad 缺截图。

---

## 8. 待办汇总

商店页：

- [x] 副标题、描述、关键词、宣传文本、分类、版权草稿
- [ ] 以上内容贴进 App Store Connect；年龄分级按商店材料答完
- [ ] iPhone 截图；iPad 13 英寸截图
- [x] 公开 HTTPS 隐私政策 URL：`https://htzclass.com/shanben/store-privacy.html`
- [ ] 支持 URL 填进 App Store Connect
- [x] 登录页 / 帮助标题与「黄庭书院」对齐

合规：

- [ ] 填 App 隐私问卷
- [x] 审核备注草稿
- [ ] 准备审核账号
- [x] 包内协议 / 隐私政策开发者写成珠海内心文化传播有限公司
- [ ] 核对 ASC 销售方名称

工程与运维：

- [ ] 登记 App ID `cn.org.htz.next.HTZNext` 与微信 Bundle
- [ ] 生产 Apple 登录
- [ ] 真机冒烟（歌词、Apple 登录、注销）
- [ ] 强制升级保持关闭后再提审；后台「升级配置」里上架包开关不要打开

中国大陆（若上架）：

- [ ] App 备案号
- [ ] 法务确认是否需要《互联网宗教信息服务许可证》
