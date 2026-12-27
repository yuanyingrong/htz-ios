## 1. Foundation

- [x] 1.1 `QuickNotes` package, `RecordStore` (per-account JSON), `NoteCalendar`.
- [x] 1.2 `ReminderClient` + `ReminderSettingsFeature` (one repeating daily notification per module).
- [x] 1.3 日课 tab in `RootView`, `quickNotesEnabled` setting, `QuickNotesTests` in CI.

## 2. 黄庭禅观察表

- [x] 2.1 Model, schema, store client, form, history, guide (五大步骤 / 五大特色), reminder.
- [x] 2.2 五大步骤 / 五大特色 wording confirmed by the owner (情绪挂碍, 时时勤拂拭).
- [x] 2.3 能量的变化 has 紧度 and 温度 only; no 速度.

## 3. 善本

- [x] 3.1 One-screen editor: text, optional 财施 / 法施 / 无畏施 / 方便施 / 改过 tag, backfill date; edit and delete an old entry.
- [x] 3.2 Copy: only record good deeds; help page with the four examples, 改过 and privacy.
- [x] 3.3 History by day, today count, total, reminder.
- [x] 3.4 每周善行小结 with a card image; share through the system share sheet, only when the user taps share; entries can be left off the card.
- [x] 3.5 No pressure: no streaks, no red dots, neutral empty state, gentle reminder copy.
- [ ] 3.6 WeChat-specific sharing for the card (system share sheet already offers WeChat when installed).
- [ ] 3.7 Review the four-施 example wording with the owner.

## 4. 宽两秒

- [x] 4.1 Stage picker (宽两秒 → 成人成己 → 大小先后): asked once on first visit, changeable any time.
- [x] 4.2 宽两秒 stage: the four steps in the course wording plus the course picture ("练习说明"); every stage shows the same sentence pattern (心情来的时候，宽两秒，再 + step 4). No 今天做的事 / 今天说的话 notes.
- [x] 4.3 "次数 +1" (tap), today and total counts, 撤销最近一次 (today only), history by day, reminder.
- [x] 4.4 Copy review: a test fails if any on-screen text says 情绪管理 and similar.
- [x] 4.5 成人成己 / 大小先后 share steps 1–3 with 宽两秒; step 4 is 做成人成己的事 / 做事情要大小先后 (`WaitContent.steps(for:)`); 成人成己 has its own course picture.
- [x] 4.6 Step 2 is 用手按着内心 in every stage (follows the new 成人成己 picture).
- [x] 4.7 One course picture for all three stages; only step 4 is redrawn per stage (继续说话动作 / 做成人成己的事 / 做事情要大小先后). The source picture wrote 成人成已; redrawn as 成人成己.

- [x] 4.8 Daily goal per stage (宽两秒 20, 成人成己 30, 大小先后 40): progress ring on the page, 今日 N / goal on the 日课 card, goal in the stage picker and practice page; calm wording (no "还差").
- [x] 4.9 Conditional 宽两秒 zeroing reminders (`WaitReminderPlanner` / `WaitReminderNotifier`): default on; default 12:00 / 17:30 / 20:30, times adjustable in order and bedtime before 21:00; plan up to 4 days of one-shots; skip a day once the stage goal is met; copy checked by `WaitReminderTests` (no 还差 / countdown / today's tap count).
- [ ] 4.10 Real-device check: permission prompt on first open, schedule / clear after reaching the goal (including widget / Control Center `WaitReminderCenter.clearToday()`).

## 4b. 宽两秒 widgets

- [x] 4b.1 `QuickNotesCore` (no dependencies): records, calendar, 宽两秒 model and `WaitCounter`, shared by the app and the widget extension.
- [x] 4b.2 App Group `group.cn.org.htz.next.HTZNext`: records live in the group container (old records are copied over once); the app copies the signed-in account into the group on launch, login and logout.
- [x] 4b.3 Widget extension `HTZNextWidgets`: small home-screen widget (today's count + +1), lock-screen circular and rectangular widgets, Control Center button (iOS 18), all running `AddWaitIntent` (`.alwaysAllowed`).
- [x] 4b.6 养气功课 widget (small, medium, lock-screen circular and rectangular): today's score, the seven 印章 lit by whether that item has points, a bar per item in the medium size. Uses `PracticeReader.today`, the same function the 日课 hub calls, so the two never show different scores. Wording only goes up (no 还差); checked in `WidgetCopyTests`.
- [x] ~~4b.7~~ **（已取消：善本改为全 H5，小组件已删，见 `shanben-circle` 第 6 节）** 善本 widget (small, lock-screen circular and rectangular): today's count and the running total. 善本 needs typing, which a widget cannot do, so tapping opens the 善本 page. An empty day uses the same neutral line as the page. `DeedCounter` reads only `id` and `occurredAt` from `deeds.json` (read-only) and a test writes the file with the real `DeedEntry` to catch a rename on either side.
- [x] 4b.8 Tapping a widget opens its page through `htznext://quicknotes/deed|practice|wait` (`QuickNotesLink`, one definition for the widget and the app). The app clears the 日课 stack first, so Back always lands on the hub. If the 日课 switch in 系统设置 is off the app just opens. The WeChat SDK never sees these links.
- [x] 4b.8a The 宽两秒 widget does the same: tapping anywhere except the +1 button opens the 宽两秒 page; the +1 button (and the Control Center button) still record one tap without opening the app. `testEveryLinkOpensExactlyOnePage` fails if a new link is added without a page behind it.
- [x] 4b.9 The app refreshes the widgets after every 善本 or 养气功课 write (not only when it comes forward).
- [ ] 4b.10 Look at the two new widgets on a real device (rendered here with `ImageRenderer` and checked in the simulator for the link only; the Home Screen itself was not driven).
- [ ] 4b.4 Check on a real device: App Group signing, lock-screen widget (asks to unlock), Control Center button from the lock screen.
- [ ] 4b.5 Siri / Shortcuts phrase for 宽两秒 (not requested yet).

## 4c. 每日打卡 moves into 日课

- [x] 4c.1 Check-in stats and the web page moved from `Home` to `QuickNotes` (`CheckInStats`, `CheckInPage`); Home no longer shows the stats card and 我的 no longer lists 每日打卡.
- [x] 4c.2 日课 redesigned: 我的记录 (lock, "只有你自己看得到") with a card per module showing today and total; 打卡圈 ("十年持志 · 内容公开") with the check-in numbers, last seven days and 去打卡.
- [x] 4c.3 Settings: one 日课 switch now controls both the tab and the 打卡圈 entry and stats (the separate 每日打卡 switch was merged into it in `487f471`).
- [ ] 4c.4 Decide whether Android should follow (Android still shows the check-in stats on Home and in 我的).

## 4d. 闹钟

- [x] 4d.1 At most 9 alarms, each with a name; new / edit / delete / on-off one by one; all can be on at once.
- [x] 4d.2 Per alarm: tone (5 built-in 2-second tones, with preview), vibration, volume (own slider, not the media volume).
- [x] 4d.3 Repeat on a fixed interval of 5 / 10 / 30 / 60 / 120 minutes; up to 5 time windows a day, never crossing midnight; chosen weekdays.
- [x] 4d.4 Each ring is 2 seconds (never longer than the tone) and can be closed at once from the banner.
- [x] 4d.5 Rings in the background as a local notification titled with the alarm's name; while the app is open it rings itself at the alarm's volume.
- [x] 4d.6 Scheduler keeps within the 64-notification limit (`AlarmScheduler.pendingBudget` = 44 for alarms; 善本 / 观察表 / 养气功课 repeating reminders use 3, 宽两秒条件式归零提醒 up to 12, refill notice 1, margin 4), refills on launch / coming back / an alarm going off / account change, and says in the list how far it has scheduled.
- [ ] 4d.7 Check on a real device: background tone loudness levels (轻 / 中 / 响), vibration, the silent switch, and Focus.
- [ ] 4d.8 Tones from albums (blocked until the new 小鹅通 albums are connected): needs download, clip to ≤ 2 s, convert to caf into `Library/Sounds`.
- [ ] 4d.9 Alarm summary on the lock screen / widget (not requested).

## 4e. 养气功课 (from the standalone app)

- [x] 4e.1 Scoring engine ported to `QuickNotesCore` unchanged in its rules (作息 24, 打坐 20, 站桩 12, 宽两秒 16, 读经典 12, 饮食 10, 运动 6 = 100); the original app's self-checks became unit tests.
- [x] 4e.2 宽两秒 is not typed again: its count is today's 宽两秒 count, full marks at the current stage's goal (20 / 30 / 40). An earlier day keeps the goal of the stage it was done in.
- [x] 4e.3 今日 page (seven cards, ring, 朝气 phrase), 本月 page (calendar, total / days / average, a day's detail), saved at once, one record a day, per account.
- [x] 4e.4 读经典 is typed in minutes; when the student listened in the app today a hint offers to fill it in (never lowers what was typed).
- [x] 4e.5 Restyled to the 书院 look, keeping the 朝气 phrase and each item's seal character; at the top of 我的记录 in 日课.
- [x] 4e.6 Its own daily reminder (default 21:00, "九点将至") like the other modules.
- [ ] 4e.7 No widget for 养气功课 (not wanted for now).
- [ ] 4e.8 The standalone app has no export, so its old records cannot be brought in; decide whether to add an export there.

## 4f. Arrange the 日课 page

- [x] 4f.1 Every card on 日课 (养气功课, 善本, 宽两秒, 黄庭禅观察表, 闹钟, 每日打卡) can be shown or hidden on its own and dragged into the order the student likes, from 日课 → 编辑.
- [x] 4f.2 The cards are one ordered list (the old 我的记录 / 工具 / 打卡圈 groups are gone); the public 每日打卡 carries a 公开 tag and the page says the circle is public.
- [x] 4f.3 Hiding only changes what is drawn: records, alarms and reminders are untouched. The choice is kept per account on the device; 恢复默认 puts everything back.
- [ ] 4f.4 The seven items inside 养气功课 cannot be hidden yet (hiding one changes what 100 means; decide how scoring should treat it).

## 4g. 同步到十年持志

- [x] 4g.1 One switch in 系统设置 ("同步到十年持志", on by default, kept per account in the App Group). Off means nothing is sent, including from the widgets.
- [x] 4g.2 宽两秒, 养气功课 and 善本 changes send `saveReportInfo` (`CheckInSync`, `CheckInSyncCenter`). The app batches for 1 second; the widget and Control Center button send right after recording. A day that fails to send stays in the App Group and is retried on the next return to the foreground.
- [x] 4g.3 Each send saves the whole day, so it reads today's existing report first and changes only the fields it can compute. It stops, and does not guess, if today's report or the student's own template cannot be read.
- [ ] 4g.4 Check on a real device against 十年持志 (8081): one report per day, existing template fields kept, 精气神长养 at 1 once 50 points are reached and 0 when a past day ends without them.

## 4h. 累乘等级 (每日打卡)

- [x] 4h.1 Levels from a year's 长养 / 精进 multiplier: 1–4 at ×2 / ×10 / ×100 / ×1000; 5 = three years in a row at ×1000, 6 = ten in a row. Highest level ever reached, computed from all records, never goes down; no level below ×2 and no "0 级" (`CheckInLevel`, same cases as H5 `levelFor`).
- [x] 4h.2 Shown only on the student's own 每日打卡 card (a row at the bottom plus an explanation sheet), not in the circle, teams, rankings or widgets. Copy only says what has been reached.
- [x] 4h.3 Read-only distribution script for the real data: `htz-api-server/scripts/level-distribution.js`.
- [x] 4h.4 Thresholds fixed at ×2 / ×10 / ×100 / ×1000 by decision (not re-tuned from data). `level-distribution.js` stays available if the numbers ever need a look.

## 5. Later (need backend / decisions)

- [ ] 5.1 Community: publish, discussion, favourites (needs server API, report / block).
- [ ] 5.2 Export JSON; server sync.
- [ ] 5.3 Re-apply reminders when the account changes.
