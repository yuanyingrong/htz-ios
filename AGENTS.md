# Repository Guidelines

## What this is
黄庭禅 iOS：双轨仓库。现役开发面是 **HTZNext**（SwiftUI + TCA + SPM）。`htz/` 是 CocoaPods UIKit 遗留工程，仅在修线上兼容或对照行为时改动。Android 对照仓在 sibling：`../htz-android-ref`。

## How to run
- **HTZNext（默认）**：`open HTZNext/HTZNext.xcodeproj`，scheme `HTZNext`。
  - Build：`xcodebuild -project HTZNext/HTZNext.xcodeproj -scheme HTZNext -destination 'platform=iOS Simulator,name=iPhone 17,OS=26.5' build`
  - Package tests：`cd Packages && xcodebuild test -scheme HTZPackages-Package -destination 'platform=iOS Simulator,name=iPhone 17,OS=26.5' -only-testing:HomeTests -only-testing:PlayerFeatureTests -only-testing:QuickNotesTests -only-testing:QuickNotesCoreTests`
  - CI：`.github/workflows/package-tests.yml` 在 `master` 推送和 pull request 上只跑 `HomeTests`、`PlayerFeatureTests`、`QuickNotesTests`、`QuickNotesCoreTests`。
  - 模拟器名以本机 `xcodebuild -showdestinations` 为准（常见 iPhone 17 / OS 26.x）。
- **Legacy**：`cd htz && pod install`，再 `open htz/htz.xcworkspace`，scheme `htz`。`htz/Pods` 不入库。

## Stack
- HTZNext：Swift 5.9+ / iOS 16+ / SwiftUI / TCA / SPM（`Packages/`：NetworkKit、HTZAudio、PlayerFeature、Home、Auth、DesignSystem、QuickNotes、QuickNotesCore）
- Playback：`HTZAudio.AudioEngine`（`@MainActor` + `AVPlayer`）；TCA 经 `\.playerClient`、`\.playback`（`PlayerRelay`）
- Downloads：`\.downloads` / `DownloadCenter`；网络：`\.library` → `LibraryAPI`
- Share：`\.shareClient`（`ShareClient`）；微信 SDK 只在 app target、真机分支注入（`#if !targetEnvironment(simulator)`），并链接随仓库提供的 `HTZNext/Vendor/WechatOpenSDK`（2.0.4，仅 arm64；模拟器不链接）。HTZNext 不再依赖 `htz/Pods`，真机编译不用先 `pod install`。升级 SDK 见该目录 `README.md`。
- Dialogs：清空/退出等用 `htzConfirmSheet`；居中确认弹窗用 `htzCenterDialog`（勿再加系统 `confirmationDialog`/`alert` 做同类确认）
- Library：HTZNext **不提供应用内购买**；书架展示免费、其他平台已购，以及**未购但带试听集**的付费专辑（`Album.isLibraryVisible` = 免费 / 已购 / `hasTrial`）。未购付费专辑详情与播放队列**只保留 `is_trial` 集**，其余当不存在（无锁、无试听角标、无购买入口）。无试听的未购付费专辑整张不出现。登录/绑手机后重拉列表。服务端签名仍会拦非试听付费集；播放器若碰到拒绝仍可提示「暂无收听权限」。
- Legacy：UIKit + CocoaPods + SnapKit；类型前缀 `HTZ`

## Layout & conventions
- App shell：`HTZNext/HTZNext/`（`RootView` 用 `@ComposableArchitecture.Bindable` + `.sending` 绑 `showFullPlayer`）
- Features：`Packages/Features/{Home,Player,Auth}/`；「我的」在 `Home/Profile/`
- 日课（养气功课 / 善本 / 宽两秒 / 黄庭禅观察表）：`Packages/Features/QuickNotes/`（TCA，第 4 个 Tab，「系统设置 → 日课」开关控制，默认开）；数据层与宽两秒计数在无依赖的 `Packages/QuickNotesCore/`，供 App 和小组件共用。记录是本机 JSON，按 `unionid` 分账号，存在 App Group `group.cn.org.htz.next.HTZNext`。宽两秒小组件 / 锁屏小组件 / 控制中心按钮在 `HTZNext/HTZNextWidgets/`（扩展 iOS 17+，控制中心 iOS 18+）；养气功课小组件（小 / 中 / 锁屏）显示今日总分和七个印章（善本小组件已取消，善本整个是 H5），点一下用 `htznext://quicknotes/practice|deed|wait`（`QuickNotesLink`）打开对应页面（宽两秒小组件也一样，「+1」按钮除外，它只记一次、不打开 App），日课 Tab 没开时只打开 App；养气功课的分由 `PracticeReader.today` 算，页面和小组件共用；新增小组件文件要手动加进 `HTZNext.xcodeproj` 的 `HTZNextWidgets` 目标（不是自动收录）：扩展读不到 Keychain，由 `QuickNotesApp.syncAccount()` 把当前账号写进 App Group；扩展只链接 `QuickNotesCore`。观察表字段以课程表为准，改字段只改 `ObservationSchema`；宽两秒文案不得写成情绪管理（`WaitTests` 会检查）；宽两秒每天目标按阶段 20 / 30 / 40 次（`WaitStage.dailyGoal`），只显示进度、不倒数、不说「还差」。每日打卡（十年持志）的统计和 H5 页也在日课里（`CheckIn/`；卡片另显示本月 / 今年的长养天数和累乘值，`CheckInGrowth` 与 H5 `growthSummary` 同口径：精进 ×1.02、长养 ×1.01、打了卡没长养 ×0.99、没打卡的日子不乘，状态来自 `LibraryClient.checkInAllRecords`，取不到退回只数天数；文案只正向，累乘低于 1 不报数字；和日课共用「系统设置 → 日课」一个开关）：它是公开的打卡圈，和私有记录分两块，首页和「我的」不再放打卡入口（安卓仍在，未同步）。「日课」开关打开，底栏就出现该 Tab。闹钟在 `QuickNotes/Alarm/`（日课里的「工具」→ 闹钟）：本地通知 id 以 `htz.alarm.` 开头，系统最多同时挂 64 条，闹钟用 44 条（`AlarmScheduler.pendingBudget`；善本 / 观察表 / 养气功课提醒各 1 条，宽两秒归零提醒最多 12 条，续排提示 1 条，留 4 条余量），由 `AlarmScheduler` 取最近的并在回到前台 / 响铃后续排；App 在前台时由 `AppDelegate` 的通知代理交给 `AlarmRinger` 自己响（音量独立、2 秒、可关闭）；铃声是随包的 2 秒 caf（轻/中/响三档），要拷到 `Library/Sounds` 才能当通知铃声。养气功课（来自独立 App 养气功课）在 `QuickNotes/Practice/`，计分在 `QuickNotesCore/PracticeScoring.swift`：七项满分 100，宽两秒那 16 分取宽两秒里今天的次数、按当前阶段目标算满分（以前的日子沿用当时的阶段），读经典分钟可从「今天收听了 N 分钟」提示填入（收听时长由 App 壳通过 `ListenTimeClient` 提供）；只往上说分数，不写「还差」。善本 / 观察表 / 养气功课各有一个每日提醒（重复通知，各占 1 条名额）。**宽两秒的提醒是条件式的归零提醒**（`QuickNotesCore/WaitReminder.swift` 的 `WaitReminderPlanner`，`Wait/WaitReminderNotifier.swift` 排进系统）：**默认开**，时间固定为 12:00 / 17:30 / 20:30（学员不能选，宽两秒页的开关下面有文字说明；20:30 要早于 21 点早睡），往后排 4 天的一次性通知，今天练到阶段目标就一条不排；有累计（`WaitLogic.carriedTotal`，昨天为止的总次数）时，傍晚和睡前说累计有多少、不到会归零，累计为 0 时这两条只说今天的目标。默认开的提醒在第一次打开宽两秒页时请求通知权限，拒绝就关掉。文案只写「昨天为止的累计」和目标，不写今天点了几次（通知提前排好会过时）、不说「还差」、不倒数（`WaitReminderTests` 检查用词）。点按、换阶段、回到前台、通知响过之后都会重排（`QuickNotesApp.rescheduleAlarms()` 也排它）；小组件 / 控制中心点到目标后调 `WaitReminderCenter.clearToday()` 尽量撤掉今天的，扩展里撤不撤得到 App 排的通知要真机确认。通知带 `link` = `htznext://quicknotes/wait`，点开直接进宽两秒页。日课页的卡片可在「日课 → 编辑」里逐个显示/隐藏并拖动排序（`HubLayout`，按账号存在本机 UserDefaults；只改显示，不影响记录、闹铃和提醒）。**善本整个是 H5**（`TenYeas-Vue` 的 `/shanben`，三个页签：行事历 / 我的善本 / 善本圈）：记一笔（图片上传就是纸质善本，带日期、可只传图）、分类标签、关键词和分类检索、每周小结、行事历（月历、点某天看记录和图片、自己规划善行、一键记入善本）都在页面里，数据全在服务端（sutra `/shanben/`），App 本机不存善本（`deeds.json`、`DeedSyncEngine`、善本小组件都已删）。App 只做三件事：用 `HTZWebPage` 打开它并往 localStorage 写 `htz_token`（`Shanben/ShanbenWeb.swift`，换账号清站点数据）、页面右上角「提醒」（本地通知，`ReminderSettingsFeature` module `.deed`）、日课首页善本卡片的今日 / 累计条数（`ShanbenStatsClient` → `ShanbenService.stats()`，取不到就保持原样不归零）。善本圈有屏蔽、敏感词（只查公开内容和评论）和首次进入的须知；行事历可重复安排（每天 / 每周，最长 90 天，可一并删今后未做的）；注销账号会连善本、图片文件一起删（storage-server 要同步部署）。行事历的分享、他人浏览、复制和自定义分类在 12/15 之后。Debug 构建可用环境变量 `HTZ_API_MAIN` / `HTZ_TEST_TOKEN` / `HTZ_TEST_UNIONID` 连本机后端。善本的方案见 `openspec/changes/shanben-circle/`（里面第 3 节原生本机优先的做法已作废）。**同步到十年持志 / 打卡圈**：宽两秒、养气功课的记录一变就自动发 `saveReportInfo`（善本在 H5，离开善本页时 `CheckInSyncCenter.kick()` 补一次）（8081，只认 `userId`，不要 token），映射和网络都在 `QuickNotesCore/CheckInSync.swift`（小组件扩展也用）；模板里的空槽（线上没用到的位置回 `""` 或 `_`）不算一项，`CheckInRemote.titles(from:)` 直接跳过，剩下的项从 `value1` 按顺序填：App 里由各个 store 的 `didChange` 叫 `CheckInSyncCenter.kick()`（1 秒合并、单飞），桌面小组件 / 控制中心的 `AddWaitIntent` 记完直接发（最多等 10 秒）；发不出去就在 App Group 里留「待发的日子」，下次回到前台由 `CheckInSyncCenter.resume()` 补发；开关在「系统设置 → 同步到十年持志」（`CheckInSync.setEnabled`，按账号存在 App Group，**默认开**；关着时前面所有同步都不发，养气功课页只显示状态；开关变化时发通知让 `CheckInSyncCenter` 立刻同步）；整条覆盖保存，所以先读当天已有记录再只改能算出来的项（取不到当天记录或用户自己的模板就中止，不猜）；没记过任何东西且十年持志没有当天记录时不建空打卡；宽两秒「总次数」同 H5（没到阶段目标归零，到了加前一天总数）；模板里叫「善本」的那项写当天条数（App 同步时去服务端取，`DeedCountsSource` ← `ShanbenService.dayCounts`；小组件扩展里没有 token、取不到或没网就不动这一项，保留十年持志里已有的值，不写 0）；宽两秒页的「心得体会」（`WaitNote`，一天一条）同步到 `share`；养气功课页的「目标」（H5 叫每日反省总结，`PracticeDay.reflection`，最多 15 字，`nil` = 没写过则保留已有的）同步到 `note`；「精气神长养」`state` 不让学员选，按养气功课得分自动定：到 80 分写 2（精进），到 50 分写 1（长养），分数掉回 80 以下会改写回 1，那天过去了仍没到 50 分（且 App 里记过东西）写 0（`CheckInPayload.advanceScore` / `growthScore`；累乘：精进 ×1.02 / 长养 ×1.01 / 打了卡没长养 ×0.99 / 没打卡不乘，没有 state 的老记录和纯 H5 记录按长养算，精进从上线起累计），由 `CheckInSync.flush` 在回到前台 / 小组件点击时给过去 7 天以内还没收尾的日子补一次；单向（App → 十年持志），H5 改了不会回写 App；打卡圈只显示用户资料里 `open=1` 的人。扩展 Info.plist 带了 ATS 例外（十年持志是 http）。进行中的变更见 `openspec/changes/quick-notes/`。
- Shared：`Packages/{NetworkKit,HTZAudio,DesignSystem}/`；Android 对照图标在 `DesignSystem/.../Images.xcassets`（`HTZImage`）
- 底栏画在每个 Tab 的 NavigationStack 根上（`htzTabRoot`）。子页面盖住它；不要再单独收起/展开底栏。不要在 `RootView` body 里观察 `HTZChrome`（会在推页动画结束时整壳刷新）。
- 封面与个人头像用 `HTZRemoteImage` / `HTZImageCache`（内存+磁盘，按路径缓存，忽略签名 query）。专辑网格、收藏、播放历史、下载、迷你条、播放列表、「我的」头像走这套；不要用 `AsyncImage` 做这些。首页推荐 banner 仍是 `AsyncImage`（未改）。
- 头像以服务器 `headimgurl` 为准：微信登录只在服务器还没有头像时写入；已有头像（含旧的微信 `qlogo`）不再被微信新地址覆盖。手机号登录与微信登录同一 `unionid`，读同一份服务器资料。
- 登录后绑手机：微信**必须绑**（`allowSkip=false`）；Apple **可跳过**（App Store 4.8）。登录 / 会签发会话的请求体带 `LoginDeviceInfo`（`device_id` / `platform=ios` / `device_name` / `app_version`）。
- 应用内字号三档 `HTZFontScale`（`standard` / `large` / `xlarge`，设置页），与 H5 `htz_font_scale` 对齐；打开十年持志 / 善本 WebView 时写入。
- 搜索（`SearchFeature`）：书架可先用 `library.cachedAlbums()`；命中专辑统计只在打开「筛选专辑」时扫（`filterOpened`）；按专辑筛选时先集数升序、同一集再按命中时间升序。
- OpenSpec：`openspec/`；提交：`<Type>: <imperative>`。密钥走 xcconfig，模拟器样例凭据包在 `#if targetEnvironment(simulator)`。
- 播放：点上一集/下一集**始终按列表顺序**；随机模式只在**播完自动切歌**时生效；切歌失败须恢复上一集。带定位的起播用 `AudioEngine.play(startAt:)`（定位完成才出声）；**同一集已在播时再点另一命中只 `seek`，不要 `replaceCurrentItem` 重开**。
- 「经典学习」分钟（养气功课 / 十年持志同步）走 `StudyTimeTracker.classicTotals()`，**排除助眠专辑**（「黄庭禅静心助眠养生」及带括号后缀同名）；首页学习统计仍用 `totals()`，助眠计入。
- H5 页顶栏返回：优先走 `HTZWebBackBridge` / 页内 `onBack`（SPA `window.__htzHandleBack`），有历史先退 H5 再 dismiss。
- **远端推送**：只推 **GitHub**（`origin`）。本地可以留着 `gitee` remote，但日常推送、PR/合并申请都走 GitHub；**不要再推 Gitee**。仍推 Gitee 的只有 sibling 仓 `../sutra`。`TenYeas-Vue` 同样只推 GitHub。

## Current status (2026-12-12)
- 日常开发跟 GitHub `origin/master`；只推 GitHub，不推 Gitee。本地目录 `htz-ios`。
- **已上 master（`473c175`）**：搜索性能（书架缓存、延迟扫命中专辑、筛选按集数+时间）；搜索歌词起播定位（`play(startAt:)`、同集二次命中原地 seek、进度条不在时长未知时冲终点）；微信强制绑手机 / Apple 可跳过；`LoginDeviceInfo`；字号三档；经典学习排除助眠；闹钟编辑页与声音二级页；养气功课同步进度与「未改项不盖 H5」；WebView 返回桥与底栏安全区。包测 `SearchFeatureTests` / `PlayerFeatureTests` 已过；**真机回归见会话清单，未标 live verified**。
- 此前已合：日课整包 / 底栏 / 封面缓存、`CheckInSync`（默认开）、善本全 H5、宽两秒归零提醒、同步跳过模板空槽、十年持志补档昵称等（详见 git log）。
- 善本后续仍待：部署 sutra `api-server` + `storage-server` → H5 `deploy.sh` → App；真机验 WKWebView 选图/拍照。方案见 `openspec/changes/shanben-circle/`（第 3 节原生本机优先已作废；另有草稿 `main-admin-proxy.md`）。
- 签名与发布：Bundle `cn.org.htz.next.HTZNext`（小组件 `…widgets`）、团队 `QCGC77U855`、App Group `group.cn.org.htz.next.HTZNext`；版本 `2.1.0`（build `1`，上传需递增）。**生产 cert-server / Apple 登录生产配置仍待**。TestFlight 外测见 `TESTFLIGHT-EXTERNAL.md`。
- 进行中、未归档：`openspec/changes/quick-notes/`（`openspec/specs/` 里旧首页打卡 / 三 Tab 合同已过时）。仍开着：善本分享文案复核、小组件真机验收、同步到十年持志真机联调（4g.4）、宽两秒归零提醒真机验收、Siri 短语、安卓打卡入口、社区 / 导出 / 换号提醒。
- 闹钟真机测过（2026-11-29）；本次闹钟 UI 改版需再验。底栏返回与封面列表出图、日课小组件尚未真机验收。主机：`http://app.htzchina.org:9100`（fake-IP 代理会导致 9100 超时，需直连）。
- sibling：**TenYeas-Vue** / **htz-api-server-python** 各有本地提交未推（打卡/团队/善本 H5；扫码回调 HTTPS），不在本仓合并范围内。
