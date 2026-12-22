# Remote Codex

参考 dsh-go 的移动工作流，为本机 Coding Agent（**OpenAI Codex** 与 **Google Antigravity**）做的零依赖手机远程控制台。电脑运行官方 `codex app-server` 与 `agy acp`，手机通过带随机配对令牌的轻量桥接服务连接；无需把代码仓库、登录凭据或 API Key 放到手机里。

当前版本（`0.2.0`）是可安装 PWA，适用于 Android 和 iPhone：默认同时接入本机 Codex 与 Antigravity，支持发起/继续会话、查看流式消息与思考/计划/工具过程、运行中插话（Codex）、停止任务，以及在手机上处理命令、文件写入与工具权限审批。

## 快速开始

要求：Node.js 20+，电脑已安装并登录 Codex CLI 或 Antigravity CLI（`agy`）中的至少一个。

```bash
git clone https://github.com/Nicksxs/remoteCodex.git
cd remoteCodex
npm start
```

默认只监听 `127.0.0.1`，用于电脑本机预览。让同一 Wi-Fi 下的手机访问：

```bash
npm run lan
```

终端会打印配对二维码和一个带 `#token=...` 的地址。用手机扫码或在浏览器打开地址即可完成配对。二维码完全在本机生成；令牌位于 URL fragment 中，不会随静态页面请求发送给服务器，首次配对后只保存在该浏览器的本地存储中。

打开会话列表，点“新建会话”，选择 `Codex` 或 `Antigravity` 并填写电脑上的绝对工作目录，即可发送任务。Safari 或 Chrome 中可使用“添加到主屏幕”获得接近原生 App 的体验。

## 从外网远程连接

远程模式通过 Cloudflare Quick Tunnel 建立从电脑主动发出的加密连接，不需要路由器端口映射，也不会让桥接服务监听公网网卡。先安装 `cloudflared`：

```bash
brew install cloudflared
npm run remote
```

终端会打印一个临时 `https://*.trycloudflare.com/#token=...` 配对地址和二维码。电脑上的进程保持运行时，手机可从蜂窝网络或其他 Wi-Fi 连接；按 `Ctrl+C` 会同时关闭应用和隧道。

如果希望在应用令牌之外再加一层邮箱验证码，可以把允许登录的邮箱传给远程模式：

```bash
npm run remote -- --allowed-mail you@example.com
```

可重复使用 `--allowed-mail`。Quick Tunnel 的地址每次启动都会变化，并且没有可用性保证，适合个人临时远程控制。需要固定域名和长期运行时，请创建命名的 Cloudflare Tunnel（或使用 Tailscale），把它指向 `http://127.0.0.1:4173`，并用普通的 `npm start` 启动本应用。

## 连接 Antigravity 与 Codex（默认双端同时接入）

默认启动（`npm start` / `npm run lan` / `npm run remote`）会**同时尝试连接本机 Codex 与 Antigravity**；只要任意一端可用即可正常启动，手机端可按标签（`全部 / Codex / Antigravity`）筛选历史会话，也可在“新建会话”时直接切换后端。

如需启用 Antigravity，请在电脑上安装支持 ACP 的 [Antigravity CLI](https://antigravity.google/docs/cli/acp)，确认 `agy acp --help` 可用。首次使用时运行 `agy acp --login`（或 `agy`）完成登录。

```bash
npm start                                   # 本机预览（同时连接 Codex + Antigravity）
npm run lan                                 # 同一 Wi-Fi（同时连接 Codex + Antigravity）
npm run remote                              # 外网隧道（同时连接 Codex + Antigravity）
npm run codex -- --lan                      # 仅连接 Codex
npm run antigravity -- --lan                # 仅连接 Antigravity
```

当电脑桌面端（如 `ChatGPT.app` / Codex Desktop）正占用某条历史 Codex 会话的写入锁（`already has an active writer`）时，手机端会自动退回只读（`thread/read`）打开完整历史，并在发送新消息时自动分叉（`thread/fork`）继续，无需先退出桌面客户端。

若要接管已经在 Antigravity 桌面 App 中运行的会话，请在桌面端启用 [Google Remote Control](https://antigravity.google/docs/remote-control/)，然后在手机上用同一 Google 账号打开 [Antigravity 网页](https://antigravity.google.com/)。

## 常用启动参数

```text
--lan                 监听 0.0.0.0（局域网访问）
--remote              创建临时 HTTPS 隧道（仅监听 127.0.0.1）
--allowed-mail EMAIL  远程模式增加邮箱验证码（可重复）
--host 127.0.0.1      自定义监听地址
--port 4173           自定义端口
--cwd /path/project   默认工作目录
--agent all           后端模式：all（默认，双端同时连接）、codex 或 antigravity
--codex /path/codex   自定义 Codex CLI 路径
--agy /path/agy       自定义 agy 路径（也可用 REMOTE_CODEX_AGY_BIN）
--token <secret>      固定配对令牌（也可用 REMOTE_CODEX_TOKEN）
--tls-cert cert.pem   HTTPS 证书
--tls-key key.pem     HTTPS 私钥
--verbose             输出后端与隧道日志
--no-qr               不在终端输出二维码
```

示例：

```bash
node src/server.mjs --lan --port 4173 --cwd /Users/me/dev/project
```

## 安全说明

- 默认仅监听本机回环地址；必须显式使用 `--lan`（或非回环 `--host`）才开放给局域网。
- 每次启动默认生成 192-bit 随机配对令牌，所有 `/api/*` 请求必须携带 Bearer Token。
- 手机端只被允许调用会话、消息、分叉、中断和审批相关 RPC。`thread/shellCommand`、`command/exec`、删除会话等高风险接口均未暴露。
- Codex 新会话默认使用 `on-request` 审批策略和 `workspace-write` 沙箱；界面会对 `danger-full-access` 给出额外警告。Antigravity 审批在手机端仅开放单次允许/拒绝（`allow_once` / `reject_once`）。
- `--lan` 的普通 HTTP 只适用于可信局域网。跨公网使用时，请在反向代理或私有组网入口终止 TLS，或者提供 `--tls-cert` / `--tls-key`。不要直接把明文端口映射到公网。
- `--remote` 只把本机 `127.0.0.1` 服务交给出站 HTTPS 隧道，并自动改用兼容 Quick Tunnel 的长轮询事件通道；不会开放路由器入站端口。
- 未配置 `--allowed-mail` 时，远程配对 URL 和令牌本身就是访问凭据。不要把它贴到公开聊天、截图或日志中；停止进程即可令临时地址失效。
- 手机上看到的批准动作会在电脑上产生真实修改。批准前请核对命令、工作目录和原因。

## 架构

```text
手机 PWA（public/app.js）
  │  HTTPS / SSE 或长轮询 / JSON（Bearer 配对令牌）
  ▼
Remote Codex bridge（Node.js，无第三方运行时依赖）
  ├── stdin/stdout JSON-RPC ──▶ codex app-server
  └── stdin/stdout ACP v1   ──▶ agy acp（Antigravity CLI）
                                  │
                                  ▼
                      本机工作区 + 本机 Agent 登录凭据
```

桥接层负责多后端生命周期与故障自愈、RPC 白名单、SSE/长轮询双模事件游标同步以及命名空间隔离的待审批请求保留。手机锁屏断线后重新连接，当前会话与未处理的审批均会自动恢复。

## 开发

项目没有第三方生产依赖：

```bash
npm run check
```

主要模块：

- `src/stdio-rpc.mjs`：通用子进程 `stdio` 双向行分隔 JSON-RPC 客户端
- `src/codex-client.mjs`：Codex `app-server` 握手与自动重连封装
- `src/antigravity-client.mjs`：Antigravity ACP v1 会话、思考/计划流、历史回放与权限适配层
- `src/event-buffer.mjs`：带游标断层检测的内存事件环形缓冲，支撑 SSE 与长轮询
- `src/remote-tunnel.mjs`：`cloudflared` Quick Tunnel 生命周期管理
- `src/server.mjs`：多后端路由、鉴权、RPC 白名单、审批隔离与静态资源服务
- `public/`：手机优先的全屏 PWA
- `test/`：协议适配、安全、隧道与 HTTP 桥接集成测试

## macOS 菜单栏常驻 App 与 Flutter 手机端

除了浏览器 PWA，仓库还包含两套原生客户端：

### 1. macOS 菜单栏常驻 App（`macos-menubar/`）

用系统自带 `swiftc` 即可零依赖编译为约 180KB 的原生菜单栏应用，自动固定 192-bit 令牌并管理后台桥接服务：

```bash
npm run macos:build
open dist/RemoteCodex.app
```

- 菜单栏一键切换 **Headscale / Tailscale 私网（自动识别 `100.64.x.x`）**、局域网 Wi-Fi 或 Cloudflare 临时隧道。
- 一键开关**开机自动启动**（`~/Library/LaunchAgents/com.remotecodex.menubar.plist`）。
- 弹窗展示原生二维码、一键复制配对链接与查看实时日志。

### 2. Flutter 跨平台手机 App（`mobile-flutter/`）

支持保存多台电脑主机（Headscale 固定 IP / 局域网 / 隧道）、零闪屏原生流式 Markdown 对话、双端（Codex + Antigravity）筛选与新建会话、`ask_question` 单选/多选卡片、审批底部弹窗与 Codex 桌面锁自动分叉。

- **云端直接下载 APK**：每次推送到 GitHub 后，Actions 工作流 `Build Android APK` 会自动编译并上传 `remote-codex-android-apk` 安装包。
- **本机编译**：安装 Flutter 3.24+ 后执行：
  ```bash
  cd mobile-flutter
  flutter create --platforms=android,ios --org com.remotecodex --project-name remote_codex_mobile .
  flutter pub get
  flutter run
  ```

## 当前范围

已实现：Codex 与 Antigravity 双后端同时接入、会话列表与游标分页、新建/恢复会话、桌面锁冲突无感只读与自动分叉（Codex）、模型与思考深度选择、流式回复、思考/计划/命令/文件/工具过程卡片、插话、停止、命令与权限审批、`request_user_input` 回答、锁屏重连同步和 PWA 外壳。

下一阶段适合加入图片附件、语音输入、系统推送、多主机管理，以及原生客户端外壳。当前版本刻意不在手机本地运行 Agent，也不远程暴露任意 Shell。

## 致谢与许可

产品思路参考 [dsh-go](https://github.com/ccch1mneyyy/dsh-Go)，本项目未复制其代码、品牌或素材。Remote Codex 自身代码采用 MIT 许可证。
