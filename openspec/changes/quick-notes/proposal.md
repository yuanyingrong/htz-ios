## Why

学员希望在书院 App 里随手记三件小事：善本（善行）、宽两秒（次数）、黄庭禅观察表。原先分别是两个独立 App（`shanben`、`wait2second`）加一张纸质观察表。合进书院后，账号、提醒、分享可以统一，也不用来回切 App。

## What Changes

- 底部 Tab「日课」：系统设置里「日课」或「每日打卡」任一打开就显示，默认都关。
- 三个模块都能记、能看历史、能看今日数量和累计总数；记录默认只有自己可见；每个模块单独设每日提醒。
- 工作区里已有善本、宽两秒、宽两秒小组件和黄庭禅观察表。每日打卡（十年持志）的统计和 H5 页在日课的打卡圈；首页和「我的」不再放打卡入口。
- 仍未完成的项在 `tasks.md`：善本微信卡片与四施文案、小组件真机验收、Siri 短语、安卓打卡入口是否跟进、社区 / 导出 / 换号提醒。

## Non-goals

- Siri / 快捷指令短语不在本变更里。宽两秒的主屏幕小组件、锁屏小组件和控制中心按钮在本变更里，见 `tasks.md` 第 4b 节。
- 不做连续天数、断签、红点等打卡压力。
- 宽两秒、善本的文案不写成「情绪管理」。
- 社区（发布、讨论、收藏他人内容）需要后端接口，不在第一期。

## Capabilities

### New Capabilities
- `quick-notes`: 日课 Tab、三个模块的记录与统计、每模块每日提醒、观察表字段。

### Modified Capabilities
- `app-shell`: 底栏可选第 4 个 Tab（「日课」排在「我的」前，id 3）；日课或每日打卡任一开关打开就显示。
- `profile`: 系统设置新增「日课」开关；「我的」不再列每日打卡。
- `home-ui`: 首页不再显示打卡统计。
- `account`: 十年持志打卡页改从日课进入。

## Impact

- 新 SPM 包 `Packages/Features/QuickNotes`（依赖 `NetworkKit`、`DesignSystem`、TCA）和 `Packages/QuickNotesCore`（无依赖，App 与小组件共用）。`QuickNotesTests` 和 `QuickNotesCoreTests` 加入 CI。
- `PlayerFeature/AppSettings` 新增 `quickNotesEnabled` 与 `checkInEnabled`。
- 记录在 App Group `group.cn.org.htz.next.HTZNext` 的 `QuickNotes/` 目录，按账号分开。没有 group container 时退回 Application Support，并把旧目录拷过去一次。换机或重装会丢；后续补导出和同步。
- 小组件扩展 `HTZNext/HTZNextWidgets` 读不到 Keychain，账号由 App 写入 App Group。
