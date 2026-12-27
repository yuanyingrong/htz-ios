# Project OpenSpec: HTZ iOS Modernization

## 1. Vision & Core Principles
This project aims to refactor the "黄庭禅" (HTZ) iOS application from a legacy UIKit/Singleton-heavy codebase into a modern, modular, and highly testable SwiftUI application using The Composable Architecture (TCA).

### Core Principles
- **Safety First**: The App must remain runnable at every phase.
- **Incrementalism**: Refactor one feature at a time; avoid "Big Bang" rewrites.
- **Modern Standards**: Target iOS 16+, Swift 5.9+, and SwiftUI 4.
- **Testability**: Every feature must be verifiable via unit tests (TCA TestStore).
- **Design Excellence**: Adhere to Apple's modern design language (Apple Music style).

## 2. Refactoring Goals
- **Architecture**: Transition to TCA for state management and SPM for modularity.
- **UI Framework**: Complete migration from UIKit/SnapKit to SwiftUI.
- **Data Layer**: Replace HandyJSON/SwiftyJSON with Swift `Codable`.
- **Media Core**: HTZNext plays through `HTZAudio.AudioEngine` (`AVPlayer`, `@MainActor`).
- **User Experience**: Implement Dark Mode, Dynamic Type, and high-fidelity animations.

## 3. Technical Constraints & Targets
- **Target OS**: iOS 16.0+
- **Primary Language**: Swift 5.9+
- **State Management**: The Composable Architecture (TCA) v1.10+
- **Reactive Framework**: Combine (Native)
- **Dependency Management**: HTZNext uses SPM (`Packages/`).
- **Networking**: Moya + Codable
- **Editions**: Internal scheme `HTZNext` (`cn.org.htz.next.HTZNext`) includes 日课. Store scheme `HTZStore` (same bundle ID `cn.org.htz.next.HTZNext`, distinguished by Info.plist `HTZEdition=store`) links only the shared listening modules; 日课, 善本, 打卡, and widgets stay out of that binary.
- **Persistence**: HTZNext has no Core Data stack. 日课 records are per-account JSON in App Group `group.cn.org.htz.next.HTZNext` (see the open `quick-notes` change). The store app does not use that App Group.

## 4. Non-Negotiable Capabilities (Preservation)
- **Audio Integrity**: Background playback, queue advance, seek/rate, and signed-URL streaming must stay reliable; do not regress offline local-file play.
- **Social Integration**: HTZNext sharing uses the vendored WeChat SDK at `HTZNext/Vendor/WechatOpenSDK`. QQ and Weibo are not in the HTZNext target.
- **Push Notifications**: HTZNext does not link JPush. 日课 reminders are local notifications.
- **Offline Access**: Download and cache management must not be broken during migration.

## 5. Definition of Done (DoD)
- Feature is 100% SwiftUI (except for unavoidable low-level bridges).
- Business logic is managed by TCA Reducers with associated unit tests.
- UI adheres to the `DesignSystem` token specifications.
- No memory leaks or performance regressions compared to legacy implementation.
- Zero warnings in target modules.
