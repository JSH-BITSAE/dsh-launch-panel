# DSH 启动面板（dsh-launch-panel）

> 非官方项目，由社区成员独立开发和维护，与 DeepSeek 官方无关。

Windows 上的 DeepSeek Harness 启动面板：一个 WinForms 小窗口，负责启动、接管与结束 DSH Web 服务，并把「本地地址、账户余额、资源占用、版本、更新检查」收在一屏里。服务本身以无窗口方式在后台运行，面板关闭不会影响服务。

![启动面板](docs/panel.png)

## 功能

- **启动 / 接管 / 重启 / 结束**：未运行时点「启动 Harness」；已在运行时自动接管显示，不再重复拉起；「重启 Harness」与「结束 Harness」都按进程树整树处理。
- **Web UI 自动打开**：服务就绪后，面板用 Edge 或 Chrome 的**应用模式**（独立窗口、独立配置目录）打开带访问令牌的页面；页脚可切换浏览器，选择写入 `data\panel-settings.json`，面板重启后沿用。
- **状态与地址**：运行中显示 PID、已运行时长与本地访问地址；启动过程中显示阶段（加载配置 → 连接服务 → 读取令牌 → 打开界面）与已用秒数。
- **资源占用**：CPU / 内存 / 磁盘各显示「DSH 占用量 vs 总量」，颜色分级（绿 / 琥珀 / 红）；DSH 目录大小在后台扫描，不阻塞界面。
- **账户余额**：读取 `DSH_HOME\.credentials.yaml` 里的 API Key 查询余额，每 90 秒自动刷新；刷新期间保留上一次数值，不闪烁。密钥只在后台运行空间内使用，不写入日志、不出现在命令行。
- **版本与更新检查**：从 `service.cmd` 的版本锁反查当前 DSH 版本；「检查更新」只查 npm registry，不自动升级。
- **单实例**：命名互斥体保证只开一个面板；重复双击会把已有窗口唤到前台。

## 文件

| 文件 | 作用 |
| --- | --- |
| `panel.ps1` | 面板主程序（PowerShell 5.1 + WinForms） |
| `service.cmd` | 无窗口启动 DSH Web 服务，输出写入 `logs\panel-service.log`（面板从中解析访问令牌） |
| `panel-launcher.vbs` | 静默启动器：以隐藏窗口拉起 `panel.ps1`，桌面快捷方式指向它 |
| `harness.ico` | 窗口与快捷方式图标 |

## 环境要求

- Windows 10 / 11，PowerShell 5.1（系统自带）
- Node.js 20+（`node.exe` 需在 PATH，或装在 `C:\Program Files\nodejs`；也可用环境变量 `DSH_NODE` 指定）
- 已安装 DeepSeek Harness（默认走 `<root>\npm-cache\_npx` 里的 npx 缓存，缓存不存在时回退 `npx --yes @deepseek-ai/dsh@0.2.2-rc.5`）

## 安装

1. 把整个目录放到你希望作为 DSH 根目录的位置（下面用 `<root>` 表示）。
2. 目录约定：

   ```
   <root>\
     panel.ps1  service.cmd  panel-launcher.vbs  harness.ico
     data\        DSH_HOME（配置、凭据、存储）
     logs\        panel.log / panel-service.log
     workspace\   服务的工作目录
     npm-cache\   npx 缓存（首次启动由 npx 自动创建）
   ```

   `data\`、`logs\`、`workspace\` 不存在时 `service.cmd` 会自动创建；`DSH_HOME` 默认是 `<root>\data`，已设置同名环境变量时以环境变量为准。
3. 新建桌面快捷方式，目标填 `wscript.exe "<root>\panel-launcher.vbs"`，图标选 `harness.ico`。
4. 双击快捷方式打开面板，点「启动 Harness」。

## 配置

| 位置 | 项 | 说明 |
| --- | --- | --- |
| `service.cmd` | `PINNED` | 优先使用的 npx checkout 目录名；不存在时自动选最新的可用 checkout |
| `service.cmd` | `@deepseek-ai/dsh@0.2.2-rc.5` | 缓存缺失时的回退版本 |
| 环境变量 | `DSH_PANEL_ROOT` | 覆盖面板根目录（面板与 service 不在同一目录时用） |
| 环境变量 | `DSH_NODE` | 指定 node.exe 路径 |
| 环境变量 | `DSH_HOME` | 覆盖 `DSH_HOME`（默认 `<root>\data`） |
| `data\panel-settings.json` | `webBrowser` | `edge` 或 `chrome`，由页脚切换写入 |

## 安全边界

- 访问令牌从 `logs\panel-service.log` 读取，只在内存里拼 Web UI 地址，不落盘、不写日志。
- 余额查询使用 `DSH_HOME\.credentials.yaml` 的 API Key，密钥由独立运行空间读取，不进入命令行参数与界面。
- 除余额（`api.deepseek.com`）与更新检查（`registry.npmjs.org`）外不发起网络请求；不收集、不上传任何数据。
- 结束服务只按 PID 整树杀进程，不会按镜像名误杀其它进程。

## 已知限制

- 仅支持 Windows；依赖 PowerShell 5.1 与 WinForms。
- 浏览器关闭走窗口消息（最多等约 4 秒），多标签窗口可能关不干净——面板只关闭自己打开的应用窗口。
- 更新检查只提示版本，不执行升级；升级与回滚请按 DSH 自己的流程处理。
- 首次启动需要 npx 安装 DSH 包，耗时取决于网络。

## 许可

MIT，见 [LICENSE](LICENSE)。
