## Context

依据 `黄庭书院APP善本需求文档.pdf`（2026-11-18）。截止 2026-12-15。

已确认（2026-11-23）：分期；记录页保留原生；先做 iOS；后端、H5、后台页面都由 iOS 这边的人做；默认分类自己设计；单条可设私密；R1 登录鉴权由本人负责修；CORS 由本设计决定。

现有后端（已读源码的）：

| 服务 | 技术 | 鉴权 | 备注 |
|---|---|---|---|
| `sutra/api-server`（9100） | Go + Gin + MongoDB | 请求头 `token`，查 `users.token` | 全部 POST + JSON，返回 `{code, data}`，`code=200` 成功 |
| `sutra/admin-server`（9200） | 同上 | 管理员 token | 只有接口；只设了 `Access-Control-Allow-Origin: *`，没有处理预检 |
| `sutra/storage-server`（9400） | 同上，阿里云 OSS | **只认管理员 token**（查 `admin_users`） | 学员 token 不能直接用它上传 |
| `htz-api-server-python`（8082） | FastAPI + SQLite | 无（靠 `unionid`） | 反馈、日志、统计、扫码登录 |
| `htz-api-server`（Java，8081） | Spring + MongoDB | 无（靠 `unionid`） | 十年持志、打卡圈。**源码未找到**，未读 |

## 分期

**一期（2026-12-15）**
- 原生：记一笔（文字、分类、标签、补记日期、公开 / 私密、图片）、我的历史（按日）、今日与累计统计、导入本机旧记录、每日提醒（沿用）。
- H5：善本圈（信息流、点赞、评论、举报）、纸质上传与按日期浏览（含扫码）。
- 后台：分类与标签配置、内容下架 / 恢复 / 删除、举报处理。

**二期**
- 行事历（含分享与复制）、用户自定义分类与标签、每周善行小结服务端化、通知、搜索增强。

一期不做的东西，数据表仍按完整设计建好，避免二期改表。

## Decisions

### D1 后端放 `sutra`
理由：它是唯一有 token 鉴权的后端；源码在 Gitee 且可读；Go + Mongo 适合信息流和评论；有 OSS 和 `admin-server`；不依赖找不到源码的 Java 服务。
代价：评论、点赞、通知要新写，不能复用打卡圈代码。

### D2 原生记录，H5 做社区与纸质上传
- **原生**（`QuickNotes` / `Deed`）：记录、历史、统计、提醒。直接用已有的 `token` 调 `sutra` 新接口，不经过 H5，所以没有跨域问题，手感与现有一致。
- **H5**（`TenYeas-Vue`，`/tenyears/#/shanben/...`）：善本圈、纸质上传与浏览，二期的行事历。沿用 `HTZWebPage` 的内嵌方式。
- 原生到 H5 的入口：日课「善本」页里加「善本圈」「纸质善本」两个入口。
- 理由：记录要「顺手」所以原生；社区和纸质上传变化多、要扫码直达、将来安卓可共用，所以 H5。

### D3 账号与鉴权
- 原生请求带 `token` 头（已有）。
- H5：App 把 `token` 与 `unionid`、昵称、头像一起写进 H5 的 `localStorage`（扩展 `CheckInPage.storage(...)`），H5 请求带 `token` 头。**localStorage 的键名是 `htz_token`**（十年持志 H5 自己已经在用 `token` 这个键，不能混用）；值可以是 JSON 字符串或原样字符串，H5 两种都认。
- 新接口一律走 `TokenAuthMiddleware`，`user_id` 来自 token，**不信任请求体里的 userId**。
- 换号沿用现有清 `localStorage` 的逻辑。

### D4 跨域：H5 走同域反代，不跨域（已修订）
最初的想法是在 `api-server` 里加 CORS。读了服务器上的 Apache 配置（`htz-api-server-python/fix-apache-https.sh`）之后改了：`app.htzchina.org` 已经有同域反代 `/main-api/ -> 127.0.0.1:9100`（还有 `/ten-years/ -> 8081`、`/htz-api-pyservice/ -> 8082`）。十年持志的 H5 也是这样用的，原因写在 `oss.js` 里：页面可能是 HTTPS，浏览器会拦下 HTTPS 页面里的 HTTP 请求（mixed content），而且同域没有跨域问题。
所以 H5 的接口前缀是：
- 学员：`/main-api/…`（已存在，不用改 Apache）
- 后台：`/main-admin/…` → `127.0.0.1:9200`（**Apache 里还没有，上线前要加**，见任务 5.1）
本地开发由 `vue.config.js` 的 `devServer.proxy` 做同样的转发。
已经写好的 CORS 中间件保留：不配置 `cors_allowed_origins` 时什么都不做，对线上没有影响；将来要从别的域名直接调用时可以开。
**注意：** 原生 App 用 `app.htzchina.org:9100` 直连（不经 Apache），不涉及跨域。

### D5 图片上传
`storage-server` 只认管理员 token，学员不能用。已实现的做法：
- `storage-server` 新增 `POST /post/upload/local`，只认服务间 token（和 `/post/sign` 同一套），供 `api-server` 代学员上传。
- `api-server` 新增 `POST /post/shanben/photo/upload`（multipart，字段 `file`）：按**文件内容**识别类型，只收 jpeg / png / webp（HEIC 由原生转 JPEG；gif、svg、pdf 一律拒绝）；单张 ≤5MB，超限返回 413，且不转发给 storage-server；文件名由服务端定，不用客户端的名字。
- 文件 ID 是 `storage-server` 生成的 `production/<ObjectId>`，**没有按用户分前缀**（和设计里最初写的 `shanben/{user_id}/...` 不同）。「这个文件是谁传的」记在 `shanben_uploads` 集合里。
- 善本里引用的图片必须是本人上传的；别人看到了公开善本里的 `file_id` 也不能借用。
- 图片地址：`POST /post/shanben/photo/urls` 批量换 1 小时有效的签名地址（≤30 个），只给看得见的（自己传的，或被一条对自己可见的善本引用的）；私密、下架、删除后立即不可见；看不见的不报错、不出现在结果里。
- 纸质善本：`/post/shanben/photo`（登记日期，默认今天，可补传）、`/get/shanben/photos`、`/delete/shanben/photo`；只有本人可见，不进圈子。
不用 Python 8082 的 `/oss/avatar`（只允许 `avatars/` 前缀）和 `/feedback/upload`（落本地磁盘）。

### D6 数据与时间
- 日期字符串 `occurred_date`（`yyyy-MM-dd`）由客户端按东八区给出，服务端校验不晚于今天；统计按它分组。
- 时间戳用秒（与 `sutra` 其余集合一致）。
- 软删除（`deleted_at`）。点赞数与评论数冗余在 deed 上，避免列表 N+1。
- **幂等：** 每条 deed 带客户端生成的 `client_id`（本机已有 UUID），`{user_id, client_id}` 唯一，导入旧记录和断网重试都不会重复。

### D7 离线与失败
原生写入先落本机待发队列，联网后发送，失败保留，不丢用户写的字。已发送的以服务端为准。

## 数据模型（MongoDB，库 `htz_sutra`）

索引必须手建（`sutra` 的 README 里是手工建索引）。

**`shanben_deeds`**
`_id`, `user_id`, `client_id`, `content`(≤500), `category_ids[]`, `tag_ids[]`, `occurred_date`, `occurred_at`, `visibility`(`shared` 默认 / `private`), `photos[]`(文件 ID), `source`(`app` / `import` / `paper`), `like_count`, `comment_count`, `created_at`, `updated_at`, `deleted_at`, `hidden`(后台下架)。
索引：`{user_id:1, occurred_date:-1}`；`{user_id:1, client_id:1}`（唯一，稀疏）；`{visibility:1, hidden:1, created_at:-1}`（善本圈）；`{category_ids:1, created_at:-1}`；`{tag_ids:1, created_at:-1}`。

**`shanben_categories`**（后台配置 + 用户自定义，用户自定义二期）
`_id`, `parent_id`, `name`, `description`, `examples[]`, `sort`, `enabled`, `scope`(`system` / `user`), `user_id`, `created_at`。

**`shanben_tags`**
`_id`, `group`(`scene` / `beneficiary` / `relation` / `custom`), `name`, `sort`, `enabled`, `scope`, `user_id`。

**`shanben_comments`**
`_id`, `deed_id`, `user_id`, `reply_to_comment_id`, `reply_to_user_id`, `content`(≤200), `created_at`, `deleted_at`。索引 `{deed_id:1, created_at:1}`。

**`shanben_likes`**
`_id`, `deed_id`, `user_id`, `created_at`。**唯一索引** `{deed_id:1, user_id:1}`。

**`shanben_reports`**
`_id`, `deed_id` 或 `comment_id`, `reporter_id`, `reason`, `status`, `created_at`。

**`shanben_paper_photos`**
`_id`, `user_id`, `date`, `file_id`, `created_at`, `deleted_at`。索引 `{user_id:1, date:1}`。

二期：`shanben_notifications`（`recipient_id`, `type`, `actor_id`, `deed_id`, `comment_id`, `read`, TTL 90 天）、`shanben_plans`（`user_id`, `date`, `title`, `category_ids[]`, `done_deed_id`）、`shanben_calendar_shares`（`user_id`, `code` 唯一, `enabled`）。

## 默认分类（草案，运营可在后台改）

命名用日常说法，括号里是资料里的原名。文案只描述「做了什么」，不写成情绪管理，不写「还差」「必须」。

| 一级 | 说明 | 细化方向与例子 |
|---|---|---|
| 财物帮助（财施） | 给人钱财、物质上的帮助 | 捐款捐物；请人吃饭、送小礼物；借东西给人；帮人垫付、代买；给父母、家人钱物；买一份困难摊贩的东西；把用不上的东西送给需要的人 |
| 观念与方法（法施） | 给人正确的观念、方法，帮人成长 | 分享一本好书、一段好文；教人一个方法；陪孩子读书；给同事讲一项技能；劝人向善、说好话；带读或做志工讲课；以身作则做榜样 |
| 排忧解难（无畏施） | 让人少一些困厄与担忧；也包括让自己更坚强 | 倾听与陪伴；安慰、鼓励；陪人度过难关；帮人化解误会；对自己：坚持做一件难的事、不怕吃苦 |
| 与人方便（方便施） | 在对方遇到障碍之前，先为他清除 | 让座、让路；扶门、帮人拿东西；指路；捡起路上的障碍物；排队礼让；把公共用品放回原位；提前替人跑腿 |
| 改过 | 记下这一天改正的一件事 | 「我改了……」。只写改的那一步，不写过错本身 |

标签（可多选）：
- 场景：家庭 / 职场 / 社区邻里 / 出行交通 / 公共场所 / 其它
- 受益对象：自己 / 他人 / 公共环境
- 关系圈（由近及远）：家人 / 亲友 / 同事同学 / 邻里 / 陌生人 / 公共

种子数据放在 `sutra/scripts/` 里，用脚本一次性导入，之后以后台为准。

## 接口（api-server，POST + JSON，需 token，返回 `{code, data}`）

**一期**
- 记录：`POST /post/shanben/deed`（新建，带 `client_id`）、`/put/shanben/deed`、`/delete/shanben/deed`；`/get/shanben/deeds`（我的，日期范围 / 分类 / 标签，游标分页）；`/get/shanben/stats`（今日、累计、分类统计）。
- 导入：`/post/shanben/deed/batch`（本机旧记录，≤100 条一批，`source=import`，幂等）。
- 圈子：`/get/shanben/circle`（`before_created_at` + `limit`，只返回 `shared` 且未下架，**直接带作者昵称、头像、点赞数、评论数、我是否点赞**）；`/post/shanben/like`（切换）；`/post/shanben/comment`、`/delete/shanben/comment`、`/get/shanben/comments`；`/post/shanben/report`。
- 归类：`/get/shanben/categories`（树形，含例子）、`/get/shanben/tags`。
- 图片与纸质：`/post/shanben/photo/upload`（multipart）、`/post/shanben/photo`（登记日期）、`/get/shanben/photos`（按日期或范围）、`/delete/shanben/photo`。

**二期**
- 用户自定义分类与标签的增删改；行事历（计划增删改、`plan/complete` 记入善本、`calendar/share`、`calendar/shared`、`calendar/fork`）；通知（列表、未读数、已读）；每周小结；圈内搜索。

admin-server（管理员 token，一期）
- 分类、标签：增删改查、排序、启用停用。
- 内容：按条件查 deed、下架、恢复、删除；处理举报；删违规评论。
- 后台页面（已定）：在 `TenYeas-Vue` 里加 `/shanben-admin`，登录用 `admin-server` 的 `/post/user/login`，且 admin-server 要对 `token` 头的预检做同样处理。如果以后找到现有的 `admin-server` 后台前端，再考虑并进去。

## H5 页面（TenYeas-Vue，一期）

- `/shanben/circle`：善本圈。信息流，点赞、评论、举报；点头像看作者的公开善本。
- `/shanben/paper`：纸质善本。选日期（默认今天）、多图上传、缩略图与大图、按日期左右切换。二维码形如 `https://app.htzchina.org/tenyears/#/shanben/paper?date=yyyy-MM-dd&from=qr`。
- `/shanben/help`：不做，沿用原生已有的善本说明页。

设计红线：无连续天数、无「还差」、无红点、空态中性文案；善本圈默认分享，但每条可在记录时设为私密。

## App 侧改动（iOS，一期）

- `NetworkKit`：新增善本相关请求与模型（走 `APIHost.main`，带 `token`）。
- `QuickNotes/Deed`：记一笔改为写服务端（含待发队列），新增「公开 / 私密」开关（默认公开）、分类与标签选择、图片；历史与统计读服务端；周小结先保持本机计算。
- 一次性导入：首次进入善本时询问；用户确认后把本机记录以 `source=import`、**默认私密**上传，避免旧记录被突然公开。
- 入口：日课「善本」页加「善本圈」「纸质善本」，用 `HTZWebPage` 打开 H5；`CheckInPage.storage(...)` 抽成通用，加入 `token`。
- 更新 `quick-notes` spec：善本由「只存本机、默认私密」改为「服务端保存、默认分享、可单条设私密」，并更新 `AGENTS.md`。

## 风险

- **已知局限（后端已实现，客户端接入时要注意）：** 图片 `file_id` 要先上传再放进善本；圈子里的图片要经 `photo/urls` 换地址，而不是直接拼 URL；`photo/urls` 一次最多 30 个。
- **R1 登录接口无鉴权，负责人：你。上线公开分享前必须修好。**
  事实：`POST /post/login/unionid` 只凭 `unionid` 就返回该用户的 `token`，不存在时还会自动建号；`unionid` 在十年持志打卡圈里是公开的（`getReportInfoByDate` 返回的 `userId` 即 `unionid`）。结果是任何人都能换到别人的 `token`，再冒名发布、评论、删除善本。
  修复时的约束（来自现有 iOS 代码）：
  1. 手机号登录（`LibraryAPI.loginWithPhone`）现在是**客户端自己用 Aliyun 校验短信**，再拿 `unionid` 去调这个接口换 token。所以不能直接把接口关掉，也不能只加一个「来源是 App」的判断。
  2. 要修的话，需要服务端自己校验：微信登录改为只用微信 `code` 换（已有 `/post/login`）；手机号登录新增服务端短信校验接口，校验通过才发 token；`/post/login/unionid` 之后只能被服务端内部使用，或要求一次性凭证。
  3. 旧版本 App（含安卓）仍在调这个接口，关闭会让老版本无法登录，需要有过渡期和强制升级策略。
  4. 另见：Python 8082 的 `getaksk` 把 Aliyun 的密钥下发给客户端，这是手机号登录依赖客户端校验的原因之一，修 R1 时一起考虑。
- **R2 内容审核。** 善本圈是 UGC，至少要有举报、下架、删除评论和后台处理。
- **R3 工期。** 22 天，一期里后端、H5、后台页面、iOS 都要做，且 R1 要在其中修。最紧的是 R1 与后端。
- **R4 扫码上传的登录（已定：一期不支持没装 App 的人）。** 扫码页只对在 App 内打开的用户可用（`localStorage` 里有 `token`）；在微信或浏览器里打开、没有 `token` 的，页面提示「请在黄庭书院 App 里打开」，不做微信网页授权，也就不依赖 R1 的修复方式。后续如果要支持，再单独做。
- **R5 Mongo 不支持中文分词的全文搜索。** 一期不做圈子搜索，只在「我的」里做简单筛选。
- **R6 老版本 App 的 H5 注入。** 老版本不会往 H5 写 `token`，所以善本 H5 只对新版本 App 可用，入口只在新版本里出现。

## 已确认（2026-11-23）

- 后台页面放 `TenYeas-Vue` 的 `/shanben-admin`。
- 没装 App 的人扫码，一期不支持，提示在 App 里打开。
- 安卓以后跟进时，同样是「原生记录 + H5 社区」。

## 待确认

无。仍然开着的只有 R1 的修复（负责人：你），它是上线公开分享的前置条件。
