## MODIFIED Requirements

### Requirement: Android-Style Home Layout
The home screen SHALL show a search field, recommended albums as wide cover banners, recent listening history, and study stats on a flat page background. The check-in stats SHALL NOT be on the home screen; they moved to 日课.

#### Scenario: Study stats
- **WHEN** the home screen appears for a logged-in user
- **THEN** it SHALL show 学习统计 (total duration, completed lessons, today, this week, this month, and a seven-day chart) from the study service.

## ADDED Requirements

### Requirement: Check-In Stats In 日课
When the 每日打卡 setting is on, 日课 SHALL show a 打卡圈 section with 打卡统计 (continuous, this month, total, and the last seven days) from the ten-year check-in service and a way in to the check-in page. The section SHALL say the circle is public and SHALL be kept apart from 我的记录, which is private.

#### Scenario: Either switch brings the tab
- **WHEN** only the 每日打卡 setting is on
- **THEN** the 日课 tab SHALL show only the 打卡圈 section
- **AND** when only the 日课 setting is on it SHALL show only 我的记录.
