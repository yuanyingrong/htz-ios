## ADDED Requirements

> 工作区变更 `openspec/changes/quick-notes/`（未归档，2026-11-11）把十年持志页改到日课的打卡圈进入，「我的」不再列每日打卡。实现以该变更的 `specs/account/spec.md` 为准。下面「Ten-Year Check-In」是变更前的合同。

### Requirement: Server Avatar Wins After First Write
Phone login and WeChat login SHALL share the same `unionid` profile. After the server has a non-empty `headimgurl`, a later WeChat login SHALL NOT overwrite it with a newer WeChat `qlogo` URL. The first WeChat login MAY create the profile (including avatar) when no server record exists, or fill an empty `headimgurl`.

#### Scenario: WeChat login after phone login
- **WHEN** the user already has a server `headimgurl` and signs in with WeChat again
- **THEN** the app SHALL leave the server avatar unchanged
- **AND** profile screens SHALL show that same avatar for both login methods.

#### Scenario: Empty server avatar
- **WHEN** the server profile has no `headimgurl` and WeChat returns one
- **THEN** the app SHALL write that WeChat avatar to the server once.

### Requirement: Bind Phone Number
A logged-in user SHALL bind a phone number with an SMS code.

#### Scenario: Successful bind
- **WHEN** the user submits a phone number and a valid code
- **THEN** the app SHALL bind it on the personal server
- **AND** sync the number to the main server.

### Requirement: Ten-Year Check-In
The profile SHALL open the existing ten-year check-in page in a web view.

#### Scenario: Open check-in
- **WHEN** the user opens 十年持志
- **THEN** the web view SHALL load `http://app.htzchina.org/tenyears/#/tenyearsHome`
- **AND** set `localStorage.unionid` to the current user's union id.

### Requirement: Feedback
The user SHALL send feedback with text and optional images.

#### Scenario: Submit feedback
- **WHEN** the user submits non-empty feedback text
- **THEN** the app SHALL upload any selected images and post the feedback
- **AND** confirm success or show the server error.

### Requirement: Reserved Apple Sign-In
The login screen SHALL show a Sign in with Apple entry without calling Apple's authorization API.

#### Scenario: Tap the reserved entry
- **WHEN** the user taps 通过 Apple 登录
- **THEN** the app SHALL explain that WeChat login is still required
- **AND** SHALL NOT start an Apple authorization request.

### Requirement: Cleartext HTTP Exception
HTZNext SHALL allow cleartext HTTP to the current main API host and the personal server host.

#### Scenario: Launch on a device
- **WHEN** the app requests those hosts over HTTP
- **THEN** App Transport Security SHALL allow the request.
