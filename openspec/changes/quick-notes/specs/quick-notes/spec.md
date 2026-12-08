## ADDED Requirements

### Requirement: Quick Notes Tab
The app SHALL show a 日课 tab before 我的 when either the 日课 setting or the 每日打卡 setting is on, and hide it (falling back to 首页 if it was selected) when both are off.

#### Scenario: Both settings off
- **WHEN** both the 日课 setting and the 每日打卡 setting are off
- **THEN** the tab bar SHALL show 首页, 专辑, 我的 only.

### Requirement: Private Local Records
Each module SHALL store its records on the device, per account, visible only to that account.

#### Scenario: Switching account
- **WHEN** another account signs in on the same device
- **THEN** it SHALL NOT see the previous account's records.

### Requirement: Counts
Each module SHALL show today's count and the all-time total, and list its history by day.

#### Scenario: New entry
- **WHEN** the user saves an entry
- **THEN** today's count and the total SHALL each increase by one.

### Requirement: Daily Reminder
Each module SHALL have its own optional daily reminder (off by default, one time per day). Notification permission SHALL be requested only when the user first turns a reminder on. Reminder copy SHALL NOT pressure the user (no streaks, no "not recorded yet").

#### Scenario: Permission denied
- **WHEN** the user turns a reminder on and notifications are not allowed
- **THEN** the switch SHALL stay off and explain how to allow notifications.

### Requirement: Observation Sheet
The 黄庭禅观察表 module SHALL record 心情名称, 心情的范围 (1–5), 紧度 / 温度 (1–10), 专注在内的 % (0–100), 观自在 (1–4: 抗拒, 忍耐, 和平共处, 欢迎它的发生（爱）) and SHALL show the 解脱情绪捆绑的五大步骤 and 黄庭禅的五大特色.

#### Scenario: Incomplete form
- **WHEN** any field is not filled
- **THEN** the save button SHALL be disabled.

#### Scenario: Backfill
- **WHEN** the user chooses another time
- **THEN** it SHALL NOT be later than now.

### Requirement: Deed Notes (善本)
The 善本 module SHALL let the user record a good deed on one screen with optional categories and tags, up to nine photos, a choice of who can see it, and an optional earlier time, SHALL prompt that only good deeds are recorded, and SHALL explain the four 施 with examples in its help page. A new deed SHALL be written to the phone first, so it can be recorded offline and shows up in the widget at once, and SHALL then be sent to the server in the background.

#### Scenario: Shared by default, private on request
- **WHEN** the user records a deed without touching the sharing switch
- **THEN** it SHALL be shared to the 善本圈
- **AND** the user SHALL be able to turn the switch off for that deed, and change it later.

#### Scenario: Offline
- **WHEN** the phone cannot reach the server while the user records, edits or deletes a deed
- **THEN** the change SHALL be kept on the phone and sent once the network is back, without losing text or sending a deed twice.

#### Scenario: Older records stay on the phone until the user agrees
- **WHEN** the phone holds deeds recorded before they could be stored on the server
- **THEN** none of them SHALL be uploaded until the user taps 放到云端
- **AND** uploaded ones SHALL stay private.

#### Scenario: Another phone
- **WHEN** the user signs in on a new phone
- **THEN** the deeds stored on the server SHALL appear on it
- **AND** a deed deleted elsewhere SHALL disappear, but only after the whole list was read.

#### Scenario: Backfill
- **WHEN** the user records a deed with an earlier time
- **THEN** it SHALL be stored and counted on that day
- **AND** a time later than now SHALL be stored as now.

#### Scenario: Edit or delete
- **WHEN** the user opens an earlier entry
- **THEN** they SHALL be able to change its text, categories, tags, photos, sharing and time, or delete it after confirming.

### Requirement: Weekly Deed Summary
The module SHALL show a 每周善行小结 for any week (Sunday to Saturday) with the count and the per-tag counts, and SHALL let the user generate a card image from it. The card SHALL only leave the device when the user taps share, and entries the user unticks SHALL NOT appear on it.

### Requirement: No Pressure
The 善本 module SHALL NOT show streaks, missed days or red dots, and an empty day SHALL use neutral wording.

### Requirement: Wait Two Seconds (宽两秒)
The 宽两秒 module SHALL let the student choose a stage (宽两秒, 成人成己, 大小先后) and change it later. Every stage SHALL show four steps in the course wording: the first three are the same in all stages, and the fourth is 继续说话动作 (宽两秒), 做成人成己的事 (成人成己) or 做事情要大小先后 (大小先后). Each stage SHALL show one sentence written the same way: 心情来的时候，宽两秒，再 followed by the fourth step (e.g. 心情来的时候，宽两秒，再做成人成己的事。). The stages SHALL NOT ask for notes of what the student did or said. Tapping 「次数 +1」 SHALL add one to today's count and to the running total, and the page SHALL show both. The wording SHALL NOT present the practice as emotion management.

#### Scenario: Daily goal
- **WHEN** the student is on 宽两秒, 成人成己 or 大小先后
- **THEN** the daily goal SHALL be 20, 30 or 40 times respectively
- **AND** the page, the 日课 card, the stage picker, the practice page and the widgets SHALL show today's count against that goal
- **AND** reaching the goal SHALL be marked calmly and counting SHALL continue past it
- **AND** the wording SHALL NOT count down or say how many are missing.

#### Scenario: Undo
- **WHEN** the student taps 撤销最近一次
- **THEN** only the newest entry of today SHALL be removed
- **AND** entries of earlier days SHALL NOT be changed.

#### Scenario: First visit
- **WHEN** the student opens 宽两秒 for the first time
- **THEN** the stage picker SHALL appear once
- **AND** closing it without a choice SHALL keep 宽两秒 and not ask again.

### Requirement: Wait Two Seconds Widgets
The app SHALL offer a home-screen widget, lock-screen widgets and (iOS 18) a Control Center button that add one 宽两秒 to the signed-in account without opening the app, and the home and lock-screen widgets SHALL show today's count. When nobody is signed in they SHALL record nothing and say so.

#### Scenario: One tap
- **WHEN** the user taps +1 on the widget
- **THEN** one entry SHALL be added to the same records the app shows
- **AND** the stage chosen in the app SHALL be stamped on it.

#### Scenario: New day
- **WHEN** midnight passes
- **THEN** the widget's today count SHALL start again from zero while the total keeps growing.

### Requirement: Daily Practice Score (养气功课)
The 日课 tab SHALL offer 养气功课: each day seven items scored out of 100 (作息 24, 打坐 20, 站桩 12, 宽两秒 16, 读经典 12, 饮食 10, 运动 6), saved on the device for the account, with a 本月 page showing the month's total, days and average. 宽两秒 SHALL NOT be typed again: its points come from the day's 宽两秒 count, full marks at the goal of the stage the student is on (earlier days keep the stage they were done in). The page SHALL show a 朝气 phrase for the total and SHALL NOT say how many points are missing.

#### Scenario: Bedtime
- **WHEN** the student picks a bedtime between 12:00 and 23:59
- **THEN** it SHALL belong to the evening before
- **AND** a bedtime after midnight SHALL count as later than 23:30.

#### Scenario: Listening hint
- **WHEN** the student has listened in the app today
- **THEN** 读经典 SHALL offer to fill in those minutes
- **AND** filling in SHALL NOT lower minutes already typed.

#### Scenario: Month figures
- **WHEN** a month is shown
- **THEN** the days counted SHALL be all of a finished month or up to today for this month, and a day nothing was recorded for SHALL count as 0 in the average.

### Requirement: Arrange The 日课 Page
The student SHALL be able to show or hide each card on the 日课 page on its own and to drag the cards into any order. The choice SHALL be kept per account on the device. Hiding a card SHALL NOT delete what it recorded nor switch off its alarms or reminders. A card whose part is switched off in 系统设置 SHALL NOT be listed or shown. The public 每日打卡 card SHALL be marked 公开.

#### Scenario: Everything hidden
- **WHEN** every card is hidden
- **THEN** the page SHALL say so and offer a way to turn them back on.

### Requirement: Alarms (闹钟)
The app SHALL offer up to 9 alarms that can be on at the same time. Each alarm SHALL have a name and SHALL be created, edited, deleted and switched on or off on its own. Each alarm SHALL have its own tone (a short built-in tone), vibration setting and volume, where the volume does not follow the media volume while the app is open.

#### Scenario: Repeating inside the day
- **WHEN** an alarm has up to 5 time windows, an interval of 5, 10, 30, 60 or 120 minutes, and chosen weekdays
- **THEN** it SHALL ring from the start of each window at that interval until the end of the window, on the chosen weekdays only
- **AND** no window SHALL cross midnight.

#### Scenario: One ring
- **WHEN** an alarm rings
- **THEN** it SHALL sound for 2 seconds, never longer than the tone itself
- **AND** while the app is open the user SHALL be able to close it at once.

#### Scenario: In the background
- **WHEN** the app is not open at the time
- **THEN** the system SHALL show a notification whose title is the alarm's name and SHALL play the alarm's tone.

#### Scenario: Notification limit
- **WHEN** the coming rings of all alarms are more than the system allows to be pending
- **THEN** the app SHALL schedule the nearest ones and keep the 日课 reminders
- **AND** SHALL refill when the app is opened, comes back, or an alarm goes off
- **AND** SHALL show how far the schedule reaches.
