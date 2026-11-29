## 0. 前置（上线前必须有结论）

- [x] 0.1 分期：一期 12/15，二期之后。
- [x] 0.2 记录页保留原生；先做 iOS；后端、H5、后台页面都是同一个人做。
- [x] 0.3 默认分类自己设计（见 design.md「默认分类」）；单条可设私密。
- [x] 0.4 CORS：在 `api-server` 里用代码加（见 design.md D4）。
- [ ] 0.5 **R1：`POST /post/login/unionid` 无鉴权的修复**（负责人：你；上线公开分享前必须完成，见 design.md R1）。
- [x] 0.6 后台页面放 `TenYeas-Vue` 的 `/shanben-admin`。
- [x] 0.7 没装 App 的人扫码，一期不支持（页面提示在 App 里打开）。
- [x] 0.8 安卓以后同样是「原生记录 + H5 社区」。

## 1. 后端（sutra）· 一期

- [x] 1.1 建集合与索引：`shanben_deeds`（含 `{user_id, client_id}` 唯一）、`categories`、`tags`、`comments`、`likes`（唯一）、`reports`、`uploads`；启动时 `EnsureShanbenIndexes()` 自动建，可重复执行。`paper_photos` 随 1.6 一起做。
- [x] 1.2 `common/types`、`common/model`：对应类型与 Model。
- [x] 1.3 `api-server`：记录新建 / 修改 / 删除、我的列表、统计、批量导入（幂等，默认私密）。
- [x] 1.4 `api-server`：善本圈（游标分页，带作者资料与我是否点赞）、点赞、评论、举报。
- [x] 1.5 `api-server`：分类与标签读取；默认分类与标签作为种子在启动时写入（`SeedShanbenCatalog`，已存在的不覆盖，运营改过的不会被还原）。
- [x] 1.6 图片上传（≤5MB，按内容识别 jpeg/png/webp）、纸质照片登记 / 浏览 / 删除、签名地址批量换取。`storage-server` 新增只认服务间 token 的 `/post/upload/local`。
- [x] 1.7 CORS：`common/server` 里先于 token 校验注册，预检直接 204，来源白名单（配置项 `cors_allowed_origins`，api-server 与 admin-server 都生效，不配置就什么都不做）。**H5 走 Apache 的同域反代 `/main-api/`、`/main-admin/`，不需要这个配置**（见 design.md D4），所以上线时不用填；它只是留作将来从别的域名直接调用的备用。
- [x] 1.8 `admin-server`：分类与标签管理（在用的不能删，只能停用）、内容查询 / 下架 / 恢复 / 删除、删违规评论、举报处理（记录处理人），每个改动写审计日志。预检由同一个 CORS 中间件处理。
- [x] 1.9 后端测试：56 个新测试全部通过（真实 MongoDB，其中 33 个记录与圈子、23 个含图片 / 后台 / 鉴权 / 跨域）。含：用真实路由与真实 token 校验遍历所有 `/shanben/` 与 `/shanben/admin/` 接口，没有 token 或乱填 token 必须 401；真实 token 决定作者；H5 跨域预检与真实请求。关键判断（私密不可见、图片签名只给看得见的、只收图片、后台鉴权、关键词不当正则、预检顺序）都做过反向检查，改坏会报红。仓库里原有的 8 个失败（小鹅通接口、webhook、后台用户更新）在原始提交上就存在，与善本无关。

## 2. H5（TenYeas-Vue）· 一期

仓库：Gitee `htzchina/TenYeas-Vue`，本地分支 `feature/shanben`（未推送）。

- [x] 2.1 请求客户端 `shanbenApi.js`：同域 `/main-api`、`/main-admin`；`token` 头；业务错误码翻成平和的中文；401 / 413 / 断网分别处理。从 localStorage 的 `htz_token` 读登录，不碰十年持志自己的 `token`。
- [x] 2.2 善本圈页 `/shanben/circle`：游标翻页（滚到底自动加载）、点赞（先变后对账，失败还原）、评论与回复、删自己的评论、举报；图片批量换签名地址；分类标签显示；补记提示。
- [x] 2.3 纸质善本页 `/shanben/paper`：扫码链接 `?date=` 直达（不合法或在未来用今天）、多图上传（浏览器端转 JPEG、最长边 2000、≤5MB）、按日期浏览、左右滑动换日期、有照片的日子快捷跳转、删除。
- [x] 2.4 未登录兜底：`localStorage` 没有 `htz_token`（或接口返回 401）时只提示「请在黄庭书院 App 里打开」，不做微信授权。
- [x] 2.5 后台 `/shanben-admin`：登录（admin-server 账号）、分类（两层）与标签的增改删与启停、内容（筛选 / 翻页 / 下架 / 恢复 / 删除）、举报（待处理 / 已处理 / 已驳回，带名字与内容，直接下架或删除）。加载失败提示并给重试，不冒充成「没有数据」。
- [x] 2.6 文案复核：页面上固定的字集中在 `COPY`，测试逐条检查不含「还差」「连续」「断」「必须」「错过」「打卡」「情绪管理」等；空状态用中性的话。
- [x] 2.7 验证：32 个新单元测试；连着本机真实的 api-server / admin-server / MongoDB（存储用一个假的文件服务）在浏览器里走通了：翻页、点赞、评论 / 回复 / 删除、举报、token 无效、上传（6MB 的 PNG 压成 2000px 的 JPEG）、非图片被服务端拒绝、日期切换、删除；后台登录（错密码提示）、分类 / 标签增改删与删除保护、内容筛选 / 下架 / 恢复 / 删除、举报处理、服务不可用时的提示。
- [ ] 2.8 在真机 App 里验证（WKWebView 里的文件选择、拍照、滑动手势、`htz_token` 注入）。
- [ ] 2.9 图片头像：圈子里作者头像目前用名字的第一个字，因为头像是文件 ID，没有可直接显示的地址；要显示真头像需要服务端返回地址。
- [ ] 2.10 二期页面：行事历、他人行事历、通知、搜索。

## 3. iOS（htz）· 一期

做法：**本机优先，后台对齐**。善本先存本机（离线也能记，小组件马上有数），每条记录自己带着「对齐到哪一步了」（`DeedSyncState`），由 `DeedSyncEngine` 在后台发到服务端、也把服务端的拉回来。这样断网、被杀进程、中途失败都不丢字。

- [x] 3.1 `NetworkKit`：`ShanbenService` / `ShanbenClient`（`HTZAPI` 里两个新 case）。失败分成「能重试」（没网、超时、登录过期、5xx、没有业务码的 4xx）和「服务端明确拒绝」（带业务码的 4xx，重试没有用）。没有业务码的 4xx（比如旧服务器对不认识的路径回纯文本 404）按「稍后重试」处理，所以 App 比后端先上线时，记录会一直待同步、不会被标成被拒绝。
- [x] 3.2 记一笔：先写本机再发；公开 / 私密开关（新记默认公开）；分类取自服务端（没网用内置的四施和改过，id 与服务端默认分类一致）；标签（场景 / 受益对象 / 关系圈）；图片最多 9 张（选完立刻转 JPEG、最长边 2000、≤5MB 上传，上传中不能保存）。
- [x] 3.3 历史与统计读本机那份（它由同步引擎和服务端对齐，换手机会拉回来）；列表里每条显示分类、图片数和一个状态（没能同步 / 待同步 / 仅本机 / 私密）。周小结先保持本机计算，按四施统计（分类对得上四施的才计入）。
- [x] 3.4 旧版记在本机的记录：学员点「放到云端」才导入（走批量接口，保持私密，`source=import`），点「先不用」就不再问；没同意之前一个字都不传。编辑旧记录它仍然只在本机。
- [x] 3.5 入口：善本页加「善本圈」「纸质善本」，用 `HTZWebPage` 打开 H5，并往页面 localStorage 写 `htz_token`（键名不能是 `token`）；换账号时清站点数据。
- [x] 3.6 测试：`DeedSyncTests`（26）、`DeedEditorTests`（含 `DeedPageTests`，共 23）、`ShanbenServiceTests`（17）、`WidgetSupportTests` 里小组件对已删除记录的处理。另有 6 个对真实后端的契约测试（`DeedSyncContractTests`，设置环境变量才跑，CI 里自动跳过）：换手机拉回来、改和删同步、私密不进善本圈、导入保持私密且幂等、被拒绝、登录过期、图片地址权限。
- [x] 3.7 更新 `quick-notes` spec 与 `AGENTS.md`；帮助页文案改成「默认分享、每条可关、存在云端、旧记录要同意才上传」，并有测试盯着不再出现过时说法。
- [x] 3.8 善本小组件（`DeedCounter`）继续读本机的 `deeds.json`：本机优先的做法下这份文件一直是完整的，不需要另做快照。已删除但还没告诉服务端的记录（`pendingDelete`）不算进条数，`WidgetSupportTests` 里用真实的 `DeedEntry` 写文件再读回来核对。
- [ ] 3.9 真机验证：相册选图、上传、善本圈和纸质善本在 WKWebView 里的表现、`htz_token` 注入、换账号。模拟器里连本机后端验证过的：分类和标签取自服务端、导入提示与导入结果、默认分享开关、两个入口。
- [ ] 3.10 **工程设置待处理（不是这次改的）：** `HTZNext.xcodeproj` 里主 App 的 Bundle ID 现在是 `cn.org.htz.next.HTZNext`，但小组件扩展还是 `cn.org.htz.next.HTZNext2.widgets`。扩展的 ID 必须以主 App 的 ID 开头，所以现在这样装不上模拟器和真机（`Mismatched bundle IDs`）。需要把扩展改成 `cn.org.htz.next.HTZNext.widgets`（或把主 App 改回 `…HTZNext2`），同时确认 App Group 与证书。
- [ ] 3.11 Debug 联调开关：`HTZ_API_MAIN`（后端地址）、`HTZ_TEST_TOKEN`、`HTZ_TEST_UNIONID` 三个环境变量只在 Debug 构建里生效，可以用 `-HTZTestAccount` 加这三个变量让模拟器连本机后端。

## 4. 二期

- [ ] 4.1 用户自定义分类与标签。
- [ ] 4.2 行事历：计划、完成记入、分享、复制（H5）。
- [ ] 4.3 通知（点赞、评论、回复；回到 App 时补拉）。
- [ ] 4.4 每周善行小结服务端化。
- [ ] 4.5 搜索增强。

## 5. 联调与上线

- [ ] 5.1 部署 `sutra` 的 `api-server`、`admin-server`；H5 用 `deploy.sh` 发布；确认上线顺序：先后端，再 H5，最后 App。
  - Apache 的 `app.htzchina.org`（80 和 443 两个 vhost）加一条 `ProxyPass /main-admin/ http://127.0.0.1:9200/` 与对应的 `ProxyPassReverse`（`/main-api/` 已经有）；`htzclass.com` 如果也要用，同样处理。
  - 两个服务的线上配置里确认已经能正常启动（会自动建善本的索引和默认分类）。
  - `admin_users` 里要有运营的账号；后台默认账号密码见 `sutra` 的 README，上线前必须改掉。
- [ ] 5.2 真机验收：登录态注入、换号清缓存、发布 / 点赞 / 评论 / 举报、上传、扫码上传、旧记录导入、断网重试。
- [ ] 5.3 运营培训：后台分类配置、内容管理、举报处理。
- [ ] 5.4 安卓后续跟进（不在本期）。
