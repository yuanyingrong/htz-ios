## MODIFIED Requirements

### Requirement: Ten-Year Check-In
The ten-year check-in page SHALL open from 日课 → 打卡圈 → 每日打卡 (when the 每日打卡 setting is on), not from the profile menu. It SHALL still load `http://app.htzchina.org/tenyears/#/tenyearsHome` in a web view and set `localStorage.unionid` to the current user's union id.

#### Scenario: Open check-in
- **WHEN** the user opens 每日打卡 in 日课
- **THEN** the web view SHALL load `http://app.htzchina.org/tenyears/#/tenyearsHome`
- **AND** set `localStorage.unionid` to the current user's union id.

#### Scenario: Profile menu
- **WHEN** the profile tab appears
- **THEN** it SHALL NOT list 每日打卡.
