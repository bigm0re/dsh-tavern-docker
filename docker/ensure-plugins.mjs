#!/usr/bin/env node
/**
 * 让容器自带 dsh-webui-auth。
 *
 * 镜像里 vendored 了一份 dsh-webui-auth（见 docker/plugins/dsh-webui-auth），
 * 这里把它以 `link:` 方式登记进 Tavern profile 的依赖与 bundle 列表 ——
 * link: 指向镜像内稳定路径，因此镜像升级插件版本时 profile 不需要改动，
 * 也不会产生 pnpm lockfile integrity 漂移的问题。
 *
 * 幂等：已经就绪时是零开销的 no-op；用户自己换过版本则完全不动。
 */
import { execFileSync } from 'node:child_process'
import { existsSync, readFileSync, writeFileSync } from 'node:fs'
import path from 'node:path'

const PROFILE_DIR = process.env.DSH_TAVERN_PROFILE_DIR ?? '/data/profiles/tavern'
const PLUGIN_DIR = process.env.DSH_TAVERN_AUTH_PLUGIN_DIR ?? '/usr/local/lib/dsh-tavern/plugins/dsh-webui-auth'
const NAME = 'dsh-webui-auth'
const SPEC = `link:${PLUGIN_DIR}`

const log = (message) => console.log(`[ensure-plugins] ${message}`)

if (process.env.DSH_TAVERN_SKIP_AUTH_PLUGIN === '1') {
  log('DSH_TAVERN_SKIP_AUTH_PLUGIN=1，跳过')
  process.exit(0)
}

const manifestPath = path.join(PROFILE_DIR, 'package.json')
const lockPath = path.join(PROFILE_DIR, 'pnpm-lock.yaml')

if (!existsSync(manifestPath)) {
  log('profile 尚未安装，跳过')
  process.exit(0)
}
if (!existsSync(path.join(PLUGIN_DIR, 'index.js'))) {
  log(`镜像内插件缺失（${PLUGIN_DIR}），跳过`)
  process.exit(0)
}

let manifest
try {
  manifest = JSON.parse(readFileSync(manifestPath, 'utf8'))
} catch (error) {
  log(`无法解析 profile package.json，跳过：${error?.message ?? error}`)
  process.exit(0)
}

const dependencies = manifest.dependencies ?? (manifest.dependencies = {})
const existing = dependencies[NAME]
const bundles = Array.isArray(manifest.dsh?.profile?.bundles) ? manifest.dsh.profile.bundles : undefined

// 用户自己指定过别的来源/版本：尊重其选择，只在明显没加载时提示。
if (existing !== undefined && existing !== SPEC) {
  log(`profile 已使用 ${NAME}@${existing}，保留用户选择，不覆盖`)
  if (bundles !== undefined && !bundles.includes(NAME)) {
    log(`提示：${NAME} 未列入 dsh.profile.bundles，不会加载；如需启用请手动加入`)
  }
  process.exit(0)
}

let manifestChanged = false
let bundlesChanged = false
if (existing === undefined) {
  dependencies[NAME] = SPEC
  manifestChanged = true
}
if (bundles !== undefined && !bundles.includes(NAME)) {
  bundles.push(NAME)
  bundlesChanged = true
}

if (!manifestChanged && !bundlesChanged) {
  log(`${NAME} 已就绪`)
  process.exit(0)
}

const previousManifest = readFileSync(manifestPath, 'utf8')
const previousLock = existsSync(lockPath) ? readFileSync(lockPath) : undefined

writeFileSync(manifestPath, `${JSON.stringify(manifest, null, 2)}\n`)
log(`已登记依赖 ${NAME}: ${SPEC}`)

if (manifestChanged) {
  try {
    execFileSync(
      'pnpm',
      ['--dir', PROFILE_DIR, 'install', '--prefer-offline', '--config.minimum-release-age=0'],
      { stdio: 'inherit', env: process.env },
    )
    log('pnpm install 完成')
  } catch (error) {
    // 安装失败必须回滚清单，否则 DSH 启动时会因为 link: 依赖未落盘而直接失败，
    // 那比「没有登录闸门」更难恢复。
    writeFileSync(manifestPath, previousManifest)
    if (previousLock !== undefined) writeFileSync(lockPath, previousLock)
    log(`pnpm install 失败，已回滚 profile 清单：${error?.message ?? error}`)
    process.exit(1)
  }
}

log('内置鉴权插件已就绪；首次访问会进入 /dsh-webui-auth/setup 创建账号')
