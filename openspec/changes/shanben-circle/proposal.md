## Why

《黄庭书院 APP 善本需求文档》（2026-11-18）要求把善本从「本机私人记录」升级为联网的善本功能：服务端保存、善本圈（默认分享、点赞评论）、可配置归类、行事历、纸质善本拍照上传。目标是配合 2027 年善本日历活动，**2026-12-15 前上线**。

现有善本（`Packages/Features/QuickNotes/.../Deed/`）是本机 JSON，按 `unionid` 分账号，不联网，且 `quick-notes` 变更明确把「社区」排除在第一期之外。这份变更补上联网部分。

## What Changes

- 分两期。一期（12/15）：服务端记录、归类与标签、善本圈（信息流、点赞、评论、举报）、纸质上传（含扫码）、统计、后台分类与内容管理。二期：行事历（含分享与复制）、用户自定义分类、每周小结服务端化、通知、搜索增强。
- 新增善本服务端，放在 `sutra`（`api-server` + `admin-server`），见 design.md。
- 记录页保留原生（`QuickNotes/Deed`），改为读写服务端；单条可设为私密，默认公开；本机已有记录由用户确认后一次性导入，导入的默认私密。
- 善本圈和纸质上传做成 H5，放进 `TenYeas-Vue`（`/tenyears/#/shanben/...`），沿用「每日打卡」的 App 内嵌方式，从日课「善本」页进入。
- 先做 iOS，安卓后续跟进。
- 扫码上传：线下活动二维码直达纸质上传页。

## Non-goals

- 不做连续天数、断签、红点、「每日必须一善」之类的压力设计（沿用 quick-notes 的 No Pressure 要求）。
- 善本文案不写成「情绪管理」。
- 不重做十年持志（8081）；本变更不依赖、也不修改它。
- 不接推送 SDK：互动提醒只在回到 App 时补拉。
- 现有登录接口（`/post/login/unionid`）无鉴权的修复不在这份变更的任务里，但它是上线公开分享的前置条件，由你负责，见 design.md 的 R1。
- 安卓入口这次不做。

## Capabilities

### New Capabilities
- `shanben-circle`: 善本服务端记录、归类、善本圈、行事历、纸质照片、统计与后台配置。

### Modified Capabilities
- `quick-notes`: 善本从「默认只有自己可见、本机保存」改为「服务端保存、默认分享、可单条设为私密」。`Requirement: Deed Notes` 与 `Requirement: Weekly Deed Summary` 里「只存本机」的说法需要改。

## Impact

- 后端：`sutra/api-server`、`sutra/admin-server`、`sutra/common`（新集合与接口）；需要加 CORS。
- H5：`TenYeas-Vue` 新增路由和页面。
- iOS：`QuickNotes/Deed`（读写服务端、待发队列、公开 / 私密、导入、入口）、`NetworkKit`（善本请求）。
- 安卓：本期不做。
- 运维：H5 通过 `TenYeas-Vue/deploy.sh` 发布；`sutra` 新接口需要部署 `api-server` 与 `admin-server`。
