# FastCMD 官网部署

本目录可以直接双击 `index.html` 预览（包括交互示例与本地字幕）。正式站点应部署在域名根路径，而不是子目录；下载走同源接口，不需要浏览器访问 GitHub。

## 方案 A：Cloudflare Pages + Functions

适合不想维护服务器的部署。新建 Pages 项目并连接此仓库，在构建设置中填写：

| 配置 | 值 |
| --- | --- |
| 根目录 | `docs/website` |
| 框架预设 | None |
| 构建命令 | `node server/build-pages.mjs` |
| 构建输出目录 | `.pages-static` |

部署会自动识别项目根目录下的 `functions/`；构建脚本仅将公开页面、资源及 `_routes.json` 放进静态输出目录。只有下载接口调用 Functions。

也可以使用 Wrangler（已登录 Cloudflare，并创建 Pages 项目）：

```sh
cd docs/website
node server/build-pages.mjs
npx wrangler pages dev .pages-static
# 确认本地页面正常后部署：
npx wrangler pages deploy .pages-static --project-name=fastcmd
```

在 Pages 项目设置中的 Variables and Secrets 可设置 `FASTCMD_GITHUB_REPO`（默认 `popkter/FastCMD`）以及可选的 `GITHUB_TOKEN`（Secret，仅用于服务端 Releases API，建议最小只读权限）。本地 Wrangler 可在不提交的 `.dev.vars` 中配置。不要将 Token 放进前端或仓库。

注意：必须走 Git 集成或 Wrangler，控制台拖拽静态文件不会部署 Functions。参见 [Pages Functions 官方说明](https://developers.cloudflare.com/pages/functions/get-started/)。
免费计划有请求额度及平台限制，实际下载速度也取决于 GitHub 到 Cloudflare 的链路；大文件由 Function 流式转发，不是 Pages 静态文件上传。

## 方案 B：Node.js 18+ + Nginx

在仓库根目录运行（无 npm install）：

```sh
node docs/website/server/download-proxy.mjs
```

打开 `http://127.0.0.1:8080`。服务同时提供 HTML、CSS、JS、真机截图、视频、字幕、练习 ZIP 和下载接口。建议生产使用仍处于维护期的 Node.js LTS。

环境变量：

| 变量 | 默认值 | 用途 |
| --- | --- | --- |
| PORT | 8080 | HTTP 端口 |
| HOST | 127.0.0.1 | 监听地址（Nginx 同机时保留默认） |
| FASTCMD_GITHUB_REPO | popkter/FastCMD | 公开发布仓库 |
| GITHUB_TOKEN | 未设置 | 可选，只用于 GitHub Releases API |

在 VPS 上用 systemd 或其他进程管理器启动服务，并将 [nginx.conf.example](server/nginx.conf.example) 的 location 配置加入自己的 HTTPS server 块，配置域名证书后重载 Nginx。务必关闭响应缓冲，避免大文件下载先落盘或积压。服务器自身必须能够访问 GitHub API、GitHub 和 GitHub Release CDN；中转不是文件镜像。

## 接口与版本策略

- `GET /api/release` 返回最新有完整安装包及配套校验文件的非草稿发布（按发布时间，预发行版同样参与）。发布工作流允许只发布部分版本，未发布的版本卡片不可下载，不混用旧版本文件。
- `GET /api/releases` 为桌面 OTA 返回按发布时间降序排列的非草稿发布列表，包含 stable 与 prerelease、标题、说明、发布时间及资产 digest。仅列出已上传且有配套 SHA-256 的三个标准版本及校验文件；下载地址为相对路径 `/downloads/tag/{tag}/{asset}`，无可用发布时返回 `[]`。
- `GET /downloads/latest/{bundled,clean,portable}` 及对应 `.sha256`：只允许六个固定名称，支持 HEAD、Range/If-Range、206/416、原生下载进度和续传。服务端仅跟随到 GitHub 的 Release 文件 CDN，不转发 Token。
- `GET/HEAD /downloads/tag/{tag}/{asset}` 按发布 tag 锁定安装包或校验文件；tag 必须 URL 编码并存在于当前发布列表，asset 只允许 `bundled`、`clean`、`portable` 及对应 `.sha256`。支持与 latest 相同的 Range/If-Range、206/416 和安全流式转发，拒绝未发布版本与任意文件名。
- 四类接口共用同一份清洗后的发布列表缓存，TTL 仍为 5 分钟，每次刷新仅请求一次 GitHub Releases API；文件本身不在应用内缓存。多个 isolate/进程的刷新时间可能不同，latest 下载或校验跨版本更新时应重新查看版本并重新下载。
- 桌面 OTA 优先直连 GitHub，仅在请求失败时自动回退 `https://fastcmd.site/api/releases`；安装包与校验文件也可自动回退至同一 tag 的官网代理地址。GitHub 成功返回已是最新时不访问官网，不新增手动切换更新源的设置。
- 未启用后端或后端异常时，页面显示提示，并提供 GitHub Releases 备用通道。

## 自测

```sh
node --test --test-isolation=none docs/website/tests/*.test.mjs
python docs/website/tests/check-site.py
```

测试使用模拟 GitHub API 与文件流，不需要 Token，也不会下载真实安装包。

## 使用指南截图来源

`assets/screenshots/` 中的五张 JPEG 直接提取自本目录原始 FastCMD Windows 录屏，统一缩放至 1280×720；未重绘软件界面。

| 截图文件 | 录屏 | 时间点 |
| --- | --- | --- |
| terminal-run.jpg | script-tour.mp4 | 2.5s |
| terminal-add-script.jpg | script-tour.mp4 | 7.0s |
| editor-param.jpg | directory-tour.mp4 | 30.0s（参数名已改为日志目录） |
| form-default.jpg | directory-tour.mp4 | 45.5s |
| console-output.jpg | directory-tour.mp4 | 52.5s |

`check-site.py` 会解码截图，校验尺寸、文件大小、亮度与像素方差。在 Windows 上可使用系统自带的 System.Drawing 解码；也支持 Pillow 或 FFmpeg。
