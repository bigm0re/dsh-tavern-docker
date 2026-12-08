# syntax=docker/dockerfile:1
#
# dsh-tavern 容器镜像
#   · 上游程序：https://github.com/flizzywine/dsh-tavern
#   · 运行期数据（apps/runtime/profiles/profile-data/logs）落在 /data 卷，
#     因此镜像只需 Node + pnpm + nginx + 官方 bootstrap 安装器 + 内置鉴权插件。
#   · 升级镜像不会动 /data 里的数据。
#
FROM node:24-bookworm

ARG UPSTREAM_REPO=flizzywine/dsh-tavern
ARG UPSTREAM_REF=main

ENV DEBIAN_FRONTEND=noninteractive

# git/tar 供官方安装器下载发布包；nginx 把只绑回环的 WebUI 转出来；
# procps 提供 pgrep（entrypoint 的存活/更新看护依赖它）；curl 供健康检查与诊断
RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      nginx-light ca-certificates git tar procps less curl \
 && rm -rf /var/lib/apt/lists/*

# Tavern 的 plugin / update 流程要求 pnpm（上游 install.sh 里的 PNPM_VERSION）。
# 与上游对齐版本，避免 Web-UI「更新」在 pnpm 版本检查处失败。
ARG PNPM_VERSION=11.25.0
ARG NPM_REGISTRY=https://registry.npmmirror.com
RUN npm install -g "pnpm@${PNPM_VERSION}" --registry="${NPM_REGISTRY}"

# 官方 bootstrap 安装器：直接取自上游同一 commit，避免版本漂移。
# CI 会把 UPSTREAM_REF 固定成解析到的 commit sha，因此镜像可复现。
RUN mkdir -p /usr/local/lib/dsh-tavern \
 && curl -fsSL --retry 3 --retry-delay 2 --retry-connrefused \
      "https://raw.githubusercontent.com/${UPSTREAM_REPO}/${UPSTREAM_REF}/install.sh" \
      -o /usr/local/lib/dsh-tavern/install.sh \
 && chmod 755 /usr/local/lib/dsh-tavern/install.sh \
 && sh -n /usr/local/lib/dsh-tavern/install.sh

# 反代配置：容器内 nginx 监听 3081，转发到只绑定 127.0.0.1 的核心应用
COPY --chmod=644 docker/nginx.conf /etc/nginx/nginx.conf
COPY --chmod=644 docker/proxy-common.conf /etc/nginx/proxy-common.conf

# 容器入口：启动 nginx -> 首次安装 -> 登记内置插件 -> 看护/自愈
COPY --chmod=755 docker/entrypoint.sh /usr/local/bin/entrypoint.sh

# 容器自带的鉴权插件（vendored 自 npm dsh-webui-auth，来源见 docker/plugins/dsh-webui-auth/PROVENANCE.md）
# 以 link: 方式登记进 profile：镜像升级即插件升级，不会产生 lockfile integrity 漂移
COPY --chmod=644 docker/plugins/dsh-webui-auth /usr/local/lib/dsh-tavern/plugins/dsh-webui-auth
COPY --chmod=755 docker/ensure-plugins.mjs /usr/local/lib/dsh-tavern/ensure-plugins.mjs

# DSH_ROOT 统一放在数据卷 /data 上，程序与用户数据一起持久化
ENV DSH_TAVERN_HOST=cli \
    DSH_TAVERN_CLI_HOME=/data \
    DSH_HOME=/data \
    DSH_TAVERN_PORT=3080

# 3081 = 对外（nginx 反代）；核心应用只监听容器内 127.0.0.1:3080，不对外发布
EXPOSE 3081

VOLUME ["/data"]

HEALTHCHECK --interval=30s --timeout=10s --start-period=180s --retries=3 \
    CMD curl -fsS -o /dev/null "http://127.0.0.1:${DSH_TAVERN_PORT:-3080}/" || exit 1

ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
