## ADDED Requirements

> 工作区变更 `openspec/changes/quick-notes/`（未归档，2026-11-11）在「日课」或「每日打卡」任一开关打开时增加第 4 个 Tab「日课」。实现以该变更为准。下面的三个 Tab 是变更前的合同。

### Requirement: SwiftUI @main Entry Point
The application SHALL use the modern Swift `@main` entry point with a struct conforming to the `App` protocol.

#### Scenario: Application Startup
- **WHEN** the application is launched
- **THEN** it SHALL initialize the `App` struct
- **AND** present the `RootView` as its initial window content.

### Requirement: Unified Modular Integration
The main App Target SHALL act as a lightweight shell that imports and integrates business features from the `Packages/` directory.

#### Scenario: Displaying Home Screen
- **WHEN** the App starts
- **THEN** it SHALL instantiate the `HomeView` from the `Home` package
- **AND** provide it with a correctly configured TCA `Store`.

### Requirement: Apple Music Style Global Navigation
The app SHALL show three tabs named 首页, 专辑, and 我的, and host the now-playing bar above the tab bar.

#### Scenario: Switching tabs
- **WHEN** the user selects a tab
- **THEN** the app SHALL show the home, album list, or profile feature for that tab
- **AND** the now-playing bar SHALL stay visible when a track is loaded.

### Requirement: Tab Bar Lives On The Tab Root
The custom tab bar SHALL be drawn on each tab's NavigationStack root (`htzTabRoot`). Pushed pages SHALL cover it. The app shell SHALL NOT hide and show the bar as a separate overlay.

#### Scenario: Return from a subpage
- **WHEN** the user pops a pushed page
- **THEN** the tab bar SHALL already be part of the revealed root (icons and titles present)
- **AND** it SHALL NOT blank, fade in, or slide back independently.

### Requirement: Now Playing Opens Full Player
The now-playing bar SHALL open the full-screen player.

#### Scenario: Tap the bar
- **WHEN** the user taps the now-playing bar
- **THEN** the full-screen player sheet SHALL be presented
- **AND** dismissing it SHALL leave playback unchanged.

### Requirement: High-Version Target
The project SHALL be configured with a minimum deployment target of iOS 16.0 to support modern SwiftUI and TCA features.

#### Scenario: Build Environment
- **WHEN** the project is compiled
- **THEN** it MUST use the iOS 16.0 SDK or newer
- **AND** require zero legacy bridging headers or CocoaPods dependencies.
