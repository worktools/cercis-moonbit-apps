<p align="center"><img src="./docs/assets/logo.svg" alt="Cercis MoonBit 标志" width="120" /></p>

# Cercis MoonBit Apps (`cercis-moonbit-apps`)

[English](./README.md) | [简体中文](./README.zh-CN.md)

[![CI](https://github.com/worktools/cercis-moonbit-apps/actions/workflows/ci.yml/badge.svg)](https://github.com/worktools/cercis-moonbit-apps/actions/workflows/ci.yml)
[![Docker Image](https://github.com/worktools/cercis-moonbit-apps/actions/workflows/docker.yml/badge.svg)](https://github.com/worktools/cercis-moonbit-apps/actions/workflows/docker.yml)
[![MoonBit 1.0](https://img.shields.io/badge/MoonBit-1.0-7c3aed)](https://www.moonbitlang.com/)
[![Status](https://img.shields.io/badge/Status-Experimental-f59e0b)](#项目定位说明)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](./LICENSE)

> [!IMPORTANT]
> **实验项目声明**：`cercis-moonbit-apps` 是一个**实验性质（Experimental）**的 MoonBit 1.0 全栈生态移植与技术探索项目，**并非实际线上生产使用的主版本**。当前真正投入日常生产运行与维护的主仓库是 **[`worktools/cercis-apps`](https://github.com/worktools/cercis-apps)**（Rust + Calcit + UnionID + Respo）。本仓库用于同步验证纯 MoonBit 三端（`native` / `js` / `wasm`）全栈工程体验，并打包了可直接运行的 Docker 镜像（`ghcr.io/worktools/cercis-moonbit-apps`）供测试与评估。

**Cercis MoonBit Apps** 是使用 **MoonBit 1.0** 全栈构建的快照式应用平台（Snapshot PaaS），完整覆盖 MoonBit 的三大编译目标（`native`、`js`、`wasm`）。

每一次部署版本（Revision）都会将**前端静态资源 + WASI 沙箱后端 + 独立的写时复制（Copy-on-Write, CoW）SQLite 数据库分支**打包为一个不可变快照：开发者与 AI Agent 可以在 `rev<seq>--<app>.<domain>` 预览域名上安全验证新代码与 Schema 迁移，确认无误后一键 `promote` 切换至 `<app>.<domain>` 主版本，且空闲应用数据库 **0 内存驻留**。

---

## 核心特性

- **纯 MoonBit 1.0 三端统一技术栈**：
  - **`native`（`cmd/cercis_server`、`cmd/cercis`）**：基于 `moonbitlang/core/async/http` 的单端口异步控制面 + 泛域名租户数据面 HTTP 服务，以及包含 22 个子命令的原生命令行工具。
  - **`js`（`web/`）**：基于 [`tiye/respo`](https://mooncakes.io/docs/tiye/respo)、[`tiye/respo_css`](https://mooncakes.io/docs/tiye/respo_css)、[`tiye/dom-ffi`](https://mooncakes.io/docs/tiye/dom-ffi) 构建的响应式管理控制台。
  - **`wasm`（`examples/moonbit-fullstack-notes/backend/`）**：直接编译为 WASI（`--target wasm`）的租户后端与定时任务示例，由 `wasmtime` 沙箱按请求拉起执行（Scale-to-Zero）。
- **每应用独立 SQLite + CoW 零拷贝分支**：
  - 基于 [`daqing/sqlite`](https://mooncakes.io/docs/daqing/sqlite)（WAL 模式）。应用无流量时不占用任何数据库进程内存。
  - 部署预览版时自动通过操作系统级写时复制（macOS APFS `cp -c` / Linux XFS & Btrfs `cp --reflink=auto`）从 `<slug>_prod.db` 派生 `<slug>_r<seq>.db`，在存在活跃 WAL 帧或普通文件系统上自动回退至事务一致的 SQLite `VACUUM INTO`。
  - 内置破坏性迁移拦截（默认拒绝 `DROP TABLE`、`DROP COLUMN`、`TRUNCATE`），`promote` 前自动创建 `pre_promote_r<seq>` CoW 快照。
- **租户级独立用户鉴权系统（`/_cercis/auth/*`）**：
  - 在 `cercis.json` 中开启 `"mode": "cercis_users"` 后，平台会在该应用自己的 SQLite 数据库内维护 `_cercis_auth_users` 与 `_cercis_auth_sessions`（与平台管理员账号完全隔离），并在 `/_cercis/auth/ui` 自动提供零依赖托管登录 / 注册 / 改密页面。
- **网页授权 CLI 登录、定时任务与一键排障（`cercis doctor`）**：
  - 支持 `cercis login` 浏览器设备码授权、声明式 WASI 定时任务（`cercis cron-list` / `cercis cron-run`）、在线 SQL 查询与快照回滚，以及 7 项自动化健康诊断 `cercis doctor <slug>`。

---

## 目录结构

```text
cercis-moonbit-apps/
├── moon.mod                      # Native 根模块 (worktools/cercis_moonbit_apps)
├── core/                         # 领域模型、`suberror CercisError`、泛域名路由、配置解析与密码学
├── storage/                      # SQLite WAL 元数据、CoW 数据库分支管理、应用独立鉴权与内容寻址存储
├── runtime/                      # Wasmtime WASI 沙箱运行器（超时控制 + JSON HTTP 响应信封解析）
├── server/                       # 单端口控制面 (/api/v1/*) + 泛域名数据面 HTTP 服务 + 定时调度器
├── cmd/
│   ├── cercis_server/            # 原生服务端入口 (`cercis_server.exe`)
│   └── cercis/                   # 原生开发者 CLI (`cercis.exe`，22 个子命令)
├── web/                          # JS 目标管理控制台 (`respo.mbt`)
├── examples/
│   └── moonbit-fullstack-notes/  # MoonBit 全栈 WASI (`--target wasm`) 示例应用
├── deploy/
│   ├── caddy/Caddyfile           # Caddy 泛域名按需签发 TLS 反向代理配置 (`/api/v1/tls-ask`)
│   └── k8s/cercis-moonbit.yaml   # Kubernetes / k3s 部署清单
├── docs/
│   ├── ARCHITECTURE.md           # 架构详解：SQLite CoW 分支、WASI 协议、应用级隔离鉴权
│   └── DEPLOYMENT.md             # Docker、泛域名 DNS、k3s 与 Caddy 部署指南
└── Dockerfile                    # 多阶段构建镜像（打包原生服务端、CLI、前端与 Wasmtime）
```

---

## 快速开始

### 环境依赖

- [MoonBit 1.0 工具链](https://www.moonbitlang.com/download/)（`moon` / `moonc v1.0.0+`）
- 系统 `libsqlite3`（macOS: `brew install sqlite`；Ubuntu/Debian: `apt-get install libsqlite3-dev`）
- `PATH` 中已安装 [`wasmtime`](https://wasmtime.dev/)（用于运行租户 WASI 后端）

### 1. 运行测试并编译三大目标产物

```bash
# 运行原生单元测试、README.mbt.md 文档测试与 HTTP 端到端集成测试（零告警门禁）
moon update
moon test --target native --deny-warn

# 编译原生服务端与 CLI
moon build --target native --release cmd/cercis_server
moon build --target native --release cmd/cercis

# 编译 respo.mbt Web 控制台 (JS 目标)
(cd web && moon update && moon check --target js --deny-warn && moon build --target js --release)

# 编译示例租户 WASI 后端 (Wasm 目标)
(cd examples/moonbit-fullstack-notes/backend && moon check --target wasm --deny-warn && moon build --target wasm --release)
```

### 2. 本地启动服务

```bash
export CERCIS_MASTER_KEY="$(openssl rand -hex 32)"
./_build/native/release/build/cmd/cercis_server/cercis_server.exe \
  --listen 127.0.0.1:7900 \
  --base-domain apps.localhost \
  --console-hosts cercis.localhost,localhost,127.0.0.1 \
  --data-dir ./data \
  --web-dist ./web
```

打开 `http://localhost:7900` 即可在 `respo.mbt` 控制台中初始化首个管理员账号（或使用命令行 `cercis register`）。

### 3. 使用 `cercis` CLI 登录、部署与排障

```bash
alias cercis="./_build/native/release/build/cmd/cercis/cercis.exe"

# 触发浏览器设备码登录（或直接注册首个管理员：`cercis register http://127.0.0.1:7900 admin secret1234`）
cercis login http://127.0.0.1:7900

# 编译并部署 MoonBit WASI 全栈示例，自动 CoW 分支迁移并提升为主版本
cercis deploy \
  --dir examples/moonbit-fullstack-notes \
  --create-if-missing \
  --promote \
  --summary "Initial MoonBit WASI snapshot"

# 运行 7 项自动化健康与数据库/WASI 诊断
cercis doctor notes
```

---

## Docker 与 Kubernetes 部署

```bash
# 使用 Docker Compose 一键试用（自动拉取 ghcr.io/worktools/cercis-moonbit-apps:latest）
cp deploy/.env.example deploy/.env
# 将 deploy/.env 中的 CERCIS_MASTER_KEY 替换为 openssl rand -hex 32 生成的随机密钥
docker compose -f deploy/docker-compose.yml --env-file deploy/.env up -d
```

关于单容器 `docker run`、泛域名 DNS（`*.apps.example.com`）、Caddy On-Demand TLS（`/api/v1/tls-ask`）与 Kubernetes / k3s（`deploy/k8s/cercis-moonbit-apps.yaml`）部署细节，请参阅：

- [架构设计说明 (`docs/ARCHITECTURE.md`)](./docs/ARCHITECTURE.md)
- [生产部署指南 (`docs/DEPLOYMENT.md`)](./docs/DEPLOYMENT.md)
- [MoonBit 1.0 开发约定 (`AGENTS.md`)](./AGENTS.md)

## 开源许可

MIT License，详见 [LICENSE](./LICENSE)。
