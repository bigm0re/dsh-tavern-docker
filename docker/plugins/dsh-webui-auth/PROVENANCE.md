# dsh-webui-auth（镜像内置副本）

| 项 | 值 |
|---|---|
| 上游仓库 | <https://github.com/Yuuz12/dsh-webui-auth> |
| npm 包 | `dsh-webui-auth@0.3.7` |
| 来源 | <https://registry.npmjs.org/dsh-webui-auth/-/dsh-webui-auth-0.3.7.tgz> |
| sha512 integrity | `sha512-nmzwAEspNzYlyF0EB/Kt/cilnJhgpdex+c7UUFmD84NJRkPxa5mPWZAQDOPrmeCG/j09QoZj6cdz3eq/O7iBUQ==` |
| 许可 | MIT（见本目录 LICENSE） |
| 内容 | 解包后的 npm 发布内容，未做任何修改 |

## 为什么内置

容器一旦暴露到公网就必须有登录闸门。把这个插件烘进镜像，可以让
「拉镜像 → 起容器 → 建账号」成为一条闭环，不依赖首次启动时的 npm 可用性，
也不会因为插件版本漂移而撞上核心 API 变化。

## 版本选择理由

- **必须 ≥ 0.3.7**：DSH 0.2.2 起 `webServer.registerFallback()` 可以登记
  `{ resource }` 对象（Web 标准 `Request`/`Response`），不再是 Node handler 函数。
  0.3.6 会在核心 token→cookie 交换时抛 `TypeError: fallback is not a function`，
  表现为带正确 `?token=` 的请求返回无 body 的 `500`。0.3.7 的
  `delegateFallback()` 同时支持 `handler` 与 `{ resource } + serveResource()`。

## 如何升级

1. 下载新版本 tarball，校验 `dist.integrity`；
2. 用解包内容整体替换本目录（保留本 `PROVENANCE.md` 并更新版本与 integrity）；
3. 提交 → CI 自动构建新镜像（tag `latest`、`<tavern 版本>`、`sha-<commit>`）。

容器内的登记逻辑（`docker/ensure-plugins.mjs`）使用 `link:/usr/local/lib/dsh-tavern/plugins/dsh-webui-auth`，
属于路径式依赖，**升级镜像即升级插件**，profile 与 lockfile 都不需要改动。
