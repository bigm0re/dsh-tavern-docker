#!/usr/bin/env bash
# dsh-tavern 容器入口：启动反代 -> 首次安装 -> 看护服务
#
# 注意：官方安装器要求 DSH_ROOT(/data) 是干净的（apps/runtime/tools/profiles/
# profile-data/source-cache/logs/backups/settings.yaml 都不能预先存在），
# 所以本脚本绝不能自己创建 /data/logs，否则首装会报"安装目录存在冲突"。
set -uo pipefail

DSH_ROOT=/data
APP_DIR="$DSH_ROOT/apps/dsh-tavern"
LOG_FILE="$DSH_ROOT/logs/tavern.log"
PID_FILE="$DSH_ROOT/logs/tavern.pid.json"
PORT="${DSH_TAVERN_PORT:-3080}"

export HOME="${HOME:-/root}"
export DSH_HOME="$DSH_ROOT"
export DSH_TAVERN_CLI_HOME="$DSH_ROOT"
export DSH_TAVERN_HOST=cli
export DSH_TAVERN_PORT="$PORT"
export PATH="$DSH_ROOT/tools/bin:$PATH"

log() { printf '[entrypoint] %s\n' "$*"; }
tavern() { node "$APP_DIR/bin/dsh-tavern.mjs" "$@"; }
installed() { [ -f "$APP_DIR/bin/dsh-tavern.mjs" ]; }
port_open() { (exec 3<>"/dev/tcp/127.0.0.1/$PORT") 2>/dev/null; }
# 只要 DSH 进程还活着就不要去打扰它，否则会和启动器的就绪探测互相打架。
dsh_running() { pgrep -f 'runtime/bin/dsh --profile' >/dev/null 2>&1; }
# 更新/安装进行中：官方更新（含 WebUI 的「更新到最新版」按钮）会执行 install.sh，
# 它必须先停掉 DSH 来重配 profile。此时看护绝不能插手。
updating() { pgrep -f 'dsh-tavern\.mjs (update|install)|install\.sh|dsh-tavern-update' >/dev/null 2>&1; }

# 【关键修复】官方 stopService 只给进程 10 秒退出，而且**明确拒绝强杀**：
#   for (let attempt = 0; attempt < 100; attempt += 1) { ... await sleep(100) }
# 实测本应用：空闲时关闭要 ~25s，正在跑后台结算(agent 任务)时可达 ~110s。
# 于是 10 秒窗口必然超时，安装器在"正在配置 Tavern"那步就报
#   服务未能在 10 秒内停止；没有强制结束进程
# → install.sh 退出码非 0 → WebUI/CLI 更新都失败。
# 这里把它放宽到 300 秒（不用强杀，不会丢数据）。
# 注意：tavern 更新会覆盖 apps/ 目录，所以每次容器启动都要重打，
# 而且更新进行中要反复打（新版文件落地后会变回 10 秒）。
patch_stop_timeout() {
    _f="$APP_DIR/bin/service-lifecycle.mjs"
    [ -f "$_f" ] || return 0
    if grep -q 'attempt < 100; attempt += 1' "$_f" 2>/dev/null; then
        sed -i 's/attempt < 100; attempt += 1/attempt < 3000; attempt += 1/' "$_f"
        sed -i 's/服务未能在 10 秒内停止/服务未能在 300 秒内停止/' "$_f"
        log "已放宽 stopService 等待窗口 10s -> 300s（否则 stop 必失败、更新会被中止）"
    fi
}

nginx -c /etc/nginx/nginx.conf &
NGINX_PID=$!
log "反代已启动：0.0.0.0:3081 -> 127.0.0.1:${PORT}（Origin 已删除，Host 保留真身）"

STOPPING=0
cleanup() {
    [ "$STOPPING" = 1 ] && return
    STOPPING=1
    log "收到停止信号，正在关闭 tavern..."
    tavern stop >/dev/null 2>&1 || true
    if [ -f "$PID_FILE" ]; then
        P=$(sed -n 's/.*"pid"[^0-9]*\([0-9][0-9]*\).*/\1/p' "$PID_FILE" | head -1)
        if [ -n "${P:-}" ]; then kill "$P" >/dev/null 2>&1 || true; fi
    fi
    kill "$NGINX_PID" >/dev/null 2>&1 || true
    exit 0
}
trap cleanup TERM INT

if ! installed; then
    log "未检测到安装，开始首次安装（需联网，通常数分钟，请耐心等待）..."
    if sh /usr/local/lib/dsh-tavern/install.sh; then
        log "首次安装完成"
    else
        log "首次安装失败：容器保持运行以便查看日志；修复后重启容器即可重试"
    fi
fi

patch_stop_timeout

# 【容器自带 dsh-webui-auth】镜像里 vendored 了一份鉴权插件，这里以 link:
# 方式登记进 profile（依赖 + dsh.profile.bundles）。幂等：已就绪时为 no-op，
# 用户自己换过版本则完全不覆盖。跳过：DSH_TAVERN_SKIP_AUTH_PLUGIN=1。
ensure_builtin_plugins() {
    _script=/usr/local/lib/dsh-tavern/ensure-plugins.mjs
    [ -f "$_script" ] || return 0
    node "$_script" || log "内置鉴权插件登记失败：Web-UI 将没有登录闸门，请检查上面的输出"
}

# 日志文件由安装器/启动器创建，这里只跟随，不创建（避免破坏首装的"干净目录"要求）
if [ -f "$LOG_FILE" ]; then
    tail -n 0 -F "$LOG_FILE" &
    TAIL_PID=$!
else
    TAIL_PID=""
fi

if installed; then
    ensure_builtin_plugins
fi

if installed && ! port_open && ! dsh_running; then
    log "启动 tavern 服务..."
    tavern start || log "启动未就绪（首启构建较慢属正常），保持等待"
fi

NEXT_NOTICE=0
HUNG_SINCE=0
while :; do
    # 更新期间要频繁补丁，所以间隔取小一点
    sleep 5

    if ! kill -0 "$NGINX_PID" 2>/dev/null; then
        log "反代进程已退出，容器停止"
        exit 1
    fi

    if [ -f "$LOG_FILE" ]; then
        if [ -z "$TAIL_PID" ] || ! kill -0 "$TAIL_PID" 2>/dev/null; then
            tail -n 0 -F "$LOG_FILE" &
            TAIL_PID=$!
        fi
    fi

    # ---- 更新/安装进行中：只补丁，绝不碰服务 ----
    if updating; then
        patch_stop_timeout
        NOW=$(date +%s)
        if [ "$NOW" -ge "$NEXT_NOTICE" ]; then
            NEXT_NOTICE=$((NOW + 300))
            log "检测到更新/安装进行中：看护暂停，并已确保 stop 等待窗口为 300s"
        fi
        continue
    fi

    # ---- 半死状态：进程还在但已不监听（例如 stop 失败后残留）----
    if installed && dsh_running && ! port_open; then
        NOW=$(date +%s)
        [ "$HUNG_SINCE" -eq 0 ] && HUNG_SINCE=$NOW
        if [ $((NOW - HUNG_SINCE)) -ge 300 ] && [ "$NOW" -ge "$NEXT_NOTICE" ]; then
            NEXT_NOTICE=$((NOW + 600))
            log "警告：DSH 进程存活但 ${PORT} 未监听已超过 5 分钟（半死状态）；可手动 stop/start 或重启容器"
        fi
        continue
    fi
    HUNG_SINCE=0

    # ---- 真崩溃：进程没了且端口没开 -> 自愈 ----
    if installed && ! port_open && ! dsh_running; then
        NOW=$(date +%s)
        if [ "$NOW" -ge "$NEXT_NOTICE" ]; then
            NEXT_NOTICE=$((NOW + 60))
            log "服务未在 ${PORT} 监听且无 DSH 进程，尝试重启..."
        fi
        tavern start || true
    fi
done
