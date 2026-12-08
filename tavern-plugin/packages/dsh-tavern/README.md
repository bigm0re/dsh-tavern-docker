<!-- Generated from the repository root README.md. -->

# dsh-tavern Docker 镜像

> 上游程序：[`flizzywine/dsh-tavern`](https://github.com/flizzywine/dsh-tavern)
> 本仓库是上游的 fork，但**只新增 `docker/` 容器化文件与 CI**，不改上游代码，
> 因此上游随時可同步（Sync fork）而不会冲突。

镜像：`ghcr.io/bigm0re/dsh-tavern-docker`

| tag | 含义 |
|---|---|
| `latest` | 上游 main 最新构建 |
| `3.5.0` | 上游 Tavern 版本号（取自上游 `package.json`） |
| `sha-1b94cb3ff7ec` | 上游 commit（12 位） |

上游一出新提交，CI 会自动产出新镜像（见「上游更新」）。

## 镜像里有什么

镜像**不含** Tavern 本体，只提供运行环境与引导器：

- `node:24-bookworm` + `pnpm@11.25.0`（Tavern 的 plugin/update 流程要求 pnpm；与上游 `install.sh` 的 `PNPM_VERSION` 对齐）
- `nginx-light`：把只绑定 `127.0.0.1` 的核心 WebUI 反代到 `0.0.0.0:3081`
- 官方 `install.sh`：构建时按上游 commit 拉取，`sh -n` 语法校验后烘进镜像
- [`dsh-webui-auth`](https://github.com/Yuuz12/dsh-webui-auth) `0.3.7`：**内置鉴权插件**（vendored，来源与 integrity 见 `docker/plugins/dsh-webui-auth/PROVENANCE.md`）
- `docker/entrypoint.sh`：启动 nginx → 首次安装 → 登记内置插件 → 看护/自愈
- `docker/ensure-plugins.mjs`：把内置插件以 `link:` 登记进 Tavern profile

Tavern 本体、DSH runtime、profiles、人物卡、会话全部落在 `/data` 卷里，由容器
第一次启动时用官方安装器下载安装，此后由应用自身更新流程维护。
**`docker pull` 新镜像不会动你的数据。**

## 部署

```bash
# 目录里只放一个 compose 文件与数据卷
curl -fsSLO https://raw.githubusercontent.com/bigm0re/dsh-tavern-docker/main/docker/compose.example.yml
docker compose -f compose.example.yml up -d
docker logs -f dsh-tavern        # 首次安装要下载发布包，通常数分钟
```

- 对外端口：`3081`（容器内 nginx）。核心应用只在容器内 `127.0.0.1:3080`，不对外发布。
- 首次安装需要能访问 GitHub / `cdn.jsdelivr.net` / `registry.npmmirror.com`。
- 数据卷 `/data`（`apps/ runtime/ profiles/ profile-data/ logs/`）**必须持久化，且不能被两个容器同时挂载**。

## 鉴权（内置，开箱即用）

首次启动完成安装后，`entrypoint.sh` 会调用 `ensure-plugins.mjs`，把内置的
`dsh-webui-auth` 以 `link:/usr/local/lib/dsh-tavern/plugins/dsh-webui-auth`
登记进 profile 的依赖与 `dsh.profile.bundles`：

- 不需要手动 `dsh plugin add`，也不依赖首次启动时 npm 的可用性；
- 升级镜像即升级插件（`link:` 指向镜像内路径，无需改 lockfile）；
- 你自己换过插件来源/版本时，脚本**不会覆盖**；
- 想完全关掉：`DSH_TAVERN_SKIP_AUTH_PLUGIN=1`。

首次访问 `http://<host>:3081/` 会进入 `/dsh-webui-auth/setup` 建账号口令；
之后资源、插件 bundle、`/api`、WebSocket 都要求登录。

> 为什么必须 ≥ `0.3.7`：DSH 0.2.2 起 `webServer.registerFallback()` 可以登记
> `{ resource }` 对象（Web 标准 `Request`/`Response`），不再是 Node handler 函数。
> `0.3.6` 会在核心 token→cookie 交换时抛 `TypeError: fallback is not a function`，
> 表现为带正确 `?token=` 的请求返回**无 body 的 500**。

### 对外暴露前还要做两件事

1. 把对外域名写进 `profiles/tavern/cordis.patch.yml` 的
   `connection.config.trustedHosts`，否则核心会以 `400 Bad Request` 拒绝该 Host。
2. 证书/TLS 交给外层（Caddy / openresty / Traefik）。nginx 会透传
   `X-Forwarded-Proto`、保留真实 `Host`，并删除 `Origin`（插件同源白名单需要）。

`docker/nginx.conf` 里额外给 `/api/dsh-tavern` 前缀补了一道 `auth_request` 会话校验：
该前缀由 Tavern 自己注册，会绕过插件的 `/api` 闸门。

## 上游更新 → 新镜像

`.github/workflows/docker-image.yml` 三种触发：

| 触发 | 行为 |
|---|---|
| `schedule`（每天 UTC 03:17） | 解析上游 main 的 commit，若 `sha-<commit>` 已存在则跳过，否则构建 |
| `push` 到 `main` | 本仓库容器化文件变更后立即重建 |
| `workflow_dispatch` | 可指定上游 commit/tag 手工构建（回滚用），可指定目标平台 |

构建时用 `--build-arg UPSTREAM_REF=<commit sha>` 把上游 commit 固定进镜像，
因此每个 tag 都可复现。

> fork 的话记得在 *Actions* 页点一次
> “I understand my workflows, go ahead and enable them”，否则工作流不会跑。

服务器侧跟进：

```bash
docker compose pull && docker compose up -d
```

或给服务加 `com.centurylinklabs.watchtower.enable=true` 交给 watchtower。

## 「更新」的两个层次（别混淆）

| 层次 | 内容 | 怎么做 |
|---|---|---|
| 镜像层 | Node / pnpm / nginx / entrypoint / install.sh / 内置插件 | `docker pull` 新镜像 + 重建容器 |
| 应用层 | Tavern 版本、DSH runtime、其余插件 | 应用内「检查更新」，或 `docker exec dsh-tavern /data/apps/dsh-tavern/bin/dsh-tavern.mjs update` |

应用层更新与镜像无关：镜像半年不更新，Tavern 也能在容器内自更新。
镜像更新只在运行环境（Node 版本、pnpm、反代配置、bootstrap、内置插件）需要变时才有意义。

## 常见坑（本仓库已规避）

- **pnpm 缺失** → `dsh plugin add` / Web-UI 更新报 `pnpm was not found`。镜像已内置。
- **`update-status.json` 必须是合法 JSON**：非法内容会让 Web-UI「检查更新」
  直接 `check.failed: SyntaxError`。
- **`stopService` 10 秒窗口太短**：空闲约 25s、满载可达 110s 才停稳，安装器会因
  “服务未能在 10 秒内停止” 中止更新。`entrypoint.sh` 在每次启动/更新时把该窗口
  改成 300s（更新会覆盖 `apps/`，所以必须每次重打）。
- **更新期间不要重启容器**：entrypoint 检测到 `dsh-tavern.mjs update` 或 `install.sh`
  在跑时会暂停看护，避免与应用自身的就绪探测互相打架。

## 目录结构

```
docker/
  Dockerfile              # 镜像定义（构建时拉上游 install.sh）
  entrypoint.sh           # nginx + 首装 + 内置插件登记 + 看护/自愈
  ensure-plugins.mjs      # 把内置 dsh-webui-auth 以 link: 登记进 profile
  nginx.conf              # 容器内反代 3081 -> 127.0.0.1:3080，含 /api/dsh-tavern 鉴权
  proxy-common.conf       # 反代公共头（保留 Host、删 Origin、透传 X-Forwarded-*）
  plugins/dsh-webui-auth/ # vendored 鉴权插件 + PROVENANCE.md
  compose.example.yml     # 部署示例
.dockerignore             # 白名单：只把 docker/ 送进 build context
README.md                 # 本文件（docker 说明）
.github/workflows/docker-image.yml
```

## 许可与声明

本仓库的容器化文件可自由使用。镜像内烘入的上游内容遵循其各自许可：
Tavern 见上游仓库，`dsh-webui-auth` 为 MIT（见 `docker/plugins/dsh-webui-auth/LICENSE`）。
本仓库不是上游官方发行版。
