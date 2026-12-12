# 善本后台反代配置（生产）

**域名：** `app.htzchina.org`  
**现象：** 后台页能打开，登录报「出了点小问题」；`/main-admin/` 返回 Apache 404。  
**原因：** 缺 `/main-admin/` → `127.0.0.1:9200`（admin-server）反代。学员端 `/main-api/`（9100）已通，与这条无关。

## 1. 确认 admin-server 在听

```bash
ss -lntp | grep 9200
```

应能看到 `*:9200`。

## 2. 改 Apache

配置文件现网一般是：

`/etc/apache2/sites-available/app-htzchina.conf`

**HTTP 和 HTTPS 两段都要改。** 在已有 `/main-api/` 后面加上：

```apache
ProxyPass /main-admin/ http://127.0.0.1:9200/
ProxyPassReverse /main-admin/ http://127.0.0.1:9200/
```

参考（紧挨现有 main-api）：

```apache
ProxyPass /main-api/ http://127.0.0.1:9100/
ProxyPassReverse /main-api/ http://127.0.0.1:9100/
ProxyPass /main-admin/ http://127.0.0.1:9200/
ProxyPassReverse /main-admin/ http://127.0.0.1:9200/
```

## 3. 检查并重载

```bash
sudo apache2ctl configtest && sudo systemctl reload apache2
```

## 4. 验收

```bash
curl -sS -X POST 'https://app.htzchina.org/main-admin/post/user/login' \
  -H 'Content-Type: application/json' \
  -d '{"user_name":"root","user_password":"root"}'
```

应返回带 `token` 的 JSON。再打开：

https://app.htzchina.org/shanben/#/shanben-admin/login

用 `root` / `root` 能登录即可。（若生产已改过默认密码，用现网账号。）

## 说明

- 只需加反代并 reload Apache；不必重发 H5。
- 需要 root/sudo；普通账号改不了该配置文件。
