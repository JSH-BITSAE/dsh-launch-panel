# DSH 启动面板（dsh-launch-panel）

> 非官方项目，由社区成员独立开发和维护，与 DeepSeek 官方无关。

Windows 上的 DeepSeek Harness 启动面板：一个 546×420 的 WinForms 单页窗口，负责启动、接管、重启与结束 DSH Web 服务。白底蓝黑界面把运行状态、运行中会话数、API 服务状态、DSH 版本集中在刊头，下方一屏显示系统资源、浏览器与账户余额。服务本身无窗口在后台运行，面板可以单独重启而不影响 DSH。当前版本 `1.4.0`（见 `VERSION`）。

![启动面板](docs/panel.png)

## 功能

- **运行状态与运行中会话数**：刊头左侧状态灯 + 大字实时显示 `n个会话运行中`；没有会话运行时显示 `当前无会话运行`。会话数每 3 秒在后台只读刷新一次，不阻塞界面。服务启动中 / 已停止 / 启动失败 / 正在重启时，大字仍显示对应状态；下方小字显示 PID 与已运行时长。
- **结束/重启前的会话保护**：点「重启 DSH」「结束 DSH」「结束 DSH 并关闭面板」时，会先通过本机 DSH 的只读 `session/list` 接口检查是否有会话正在运行。检测到运行中会话会弹出警告（例如“检测到 1 个会话正在运行”），说明当前操作会立即中断会话、未完成工作可能丢失；必须再点「确认继续」才会结束或重启 DSH，点「取消」则不做任何改动。后两者先经过原有结束确认，再弹出会话警告。无法确认会话状态时也会给出警告（默认取消）。没有运行中会话时不弹出额外警告。服务已停止时关闭面板不会误报。「重启面板」不停止 DSH，因此不受此保护限制。
- **API 服务状态**：刊头右区显示 `API服务状态正常`（异常为红色，性能下降 / 维护中为琥珀色，查询失败为红色）。每 90 秒后台静默刷新，刷新期间保留上一次的状态词，不显示「获取中…」。点击状态词可立即刷新；悬停可查看官方状态页摘要与更新时间。状态来自 DeepSeek 官方公开状态页 JSON，不调用模型。
- **DSH 版本与更新检查**：从 `service.cmd` 版本锁对应的 checkout 读取当前 DSH 版本。点击版本号查询 npm registry 的 `latest`，只检查、不升级；结果（`已是最新` / `latest:版本号` / `检查失败`）显示在版本号下方。检查期间版本号下方显示「检查中…」。
- **系统资源**：CPU / 内存 / 磁盘三行，按「DSH 占用 / 总量」显示；占用率颜色分级（绿 / 琥珀 / 红）。DSH 目录大小由后台运行空间扫描，不阻塞界面；磁盘总量取面板根目录所在驱动器。
- **浏览器选择**：可在「浏览器」块切换 Edge / Chrome，选中项以品牌蓝标示；选择写入 `data\panel-settings.json`，重启面板后沿用。打开 Web UI 使用所选浏览器的应用模式与专用配置目录。
- **账户余额**：读取 `DSH_HOME\.credentials.yaml` 的 API Key 查询余额，每 90 秒自动刷新，刷新期间保留上一次数值；刷新失败时保留旧值并写日志，只有首次加载失败才显示「获取失败」。「充值」打开 DeepSeek 充值页。密钥只在后台运行空间内使用，不写入日志、不出现在命令行。
- **三行操作按钮**：
  - 第一行「打开 Web UI」（白底蓝字，与「重启面板」同形）与「重启面板」。「重启面板」只退出并重新拉起面板进程，不停止 DSH、不关闭 Web UI；服务正在启动的阶段该按钮禁用。
  - 第二行「重启 DSH」（蓝底白字）：按进程树结束服务并关闭 Web UI，随后重新启动并自动用新令牌打开页面。
  - 第三行「结束 DSH」（白底红字，占 3/10 宽）只结束服务并关闭 Web UI，面板保持打开；「结束 DSH 并关闭面板」（红底白字，占 7/10 宽）结束服务、关闭 Web UI 并退出面板。两者结束前均有二次确认与会话保护。停止态下主按钮变为「启动服务」，右侧按钮变为「关闭面板」。
- **Web UI 自动打开**：服务就绪后，用 Edge 或 Chrome 的应用模式（独立窗口、独立配置目录）打开带访问令牌的页面；只识别标题以 `DeepSeek Harness` 结尾的应用窗口，普通浏览器窗口不会被误判或误关。
- **异步启动**：拉起服务后由 250ms 定时器推进端口探测、令牌解析与启动阶段文字，不在 UI 线程上睡眠；启动期界面保持可响应，失败或 90 秒超时都有明确状态。
- **单实例**：命名互斥体保证只开一个面板；重复双击会把已有窗口唤到前台。结束服务只按 PID 整树处理，不会按镜像名误杀其它进程。

## 文件

| 文件 | 作用 |
| --- | --- |
| `panel.ps1` | 面板主程序（PowerShell 5.1 + WinForms） |
| `service.cmd` | 无窗口启动 DSH Web 服务，输出写入 `<root>\logs\panel-service.log`（面板从中解析访问令牌） |
| `panel-launcher.vbs` | 静默启动器：以隐藏窗口拉起同目录的 `panel.ps1`；「重启面板」也经由它重新进入 |
| `harness.ico` | 窗口与快捷方式图标 |
| `VERSION` | 当前版本号（1.4.0） |
| `docs/panel.png` | 界面截图 |

## 环境要求

- Windows 10 / 11，PowerShell 5.1（系统自带）
- Node.js 20+（`node.exe` 需在 PATH，或装在 `C:\Program Files\nodejs`；也可用环境变量 `DSH_NODE` 指定）
- 已安装 DeepSeek Harness 0.3.0 线（默认走 `<root>\npm-cache\_npx` 里的 npx 缓存，缓存不存在时回退 `npx --yes @deepseek-ai/dsh@0.3.0-rc.5`）

## 安装

1. 把整个目录放到你希望作为 DSH 根目录的位置（下面用 `<root>` 表示）。
2. 目录约定：

   ```
   <root>\
     panel.ps1  service.cmd  panel-launcher.vbs  harness.ico
     data\        DSH_HOME（配置、凭据、存储）
     logs\        panel.log / panel-service.log
     workspace\   服务的工作目录
     npm-cache\   npx 缓存（首次启动自动创建）
   ```

   `data\`、`logs\`、`workspace\` 不存在时 `service.cmd` 会自动创建；`DSH_HOME` 默认是 `<root>\data`，已设置同名环境变量时以环境变量为准。
3. 新建桌面快捷方式，目标填 `wscript.exe "<root>\panel-launcher.vbs"`，图标选 `harness.ico`。
4. 双击快捷方式打开面板；服务未运行时点「启动服务」，已在运行时面板自动接管显示。

## 配置

| 位置 | 项 | 说明 |
| --- | --- | --- |
| `service.cmd` | `PINNED` | 可选：锁定 `npm-cache\_npx` 下某个 checkout 目录名；留空 = 自动选最新的可用 checkout |
| `service.cmd` | `@deepseek-ai/dsh@0.3.0-rc.5` | 缓存缺失时的回退版本，升级后同步 |
| 环境变量 | `DSH_PANEL_ROOT` | 覆盖面板根目录（面板与 service 不在同一目录时用） |
| 环境变量 | `DSH_NODE` | 指定 `node.exe` 路径 |
| 环境变量 | `DSH_HOME` | 覆盖 DSH_HOME（默认 `<root>\data`） |
| `data\panel-settings.json` | `webBrowser` | `edge` 或 `chrome`，由「浏览器」块切换时写入 |

## 安全边界

- 访问令牌从 `logs\panel-service.log` 读取，只在内存里拼 Web UI 地址，不落盘、不写日志。
- 会话数与结束前检测只调用本机 DSH 服务的只读 `session/list` RPC（令牌仅用于换取本机认证 cookie），只读取每个会话的 `running` 布尔状态用于计数与确认提示，不修改、不创建、不取消任何会话，不上传会话内容。
- 余额查询使用 `DSH_HOME\.credentials.yaml` 的 API Key，密钥由独立运行空间读取，不进入命令行参数与界面。
- 网络请求仅限：余额查询（`api.deepseek.com/user/balance`）、余额充值页（`platform.deepseek.com/top_up`，由用户点击打开）、版本检查（`registry.npmjs.org`）、API 服务状态（`cn.statuspage.flashduty.com` 与 `status.deepseek.com` 的公开 JSON 摘要）。不调用模型，不收集、不上传任何数据。
- 结束服务只按 PID 整树杀进程，不会按镜像名误杀其它进程。
- 「重启面板」只结束当前面板进程并重新拉起同目录的 `panel-launcher.vbs`；不触碰 DSH 服务与 Web UI。

## 已知限制

- 仅支持 Windows；依赖 PowerShell 5.1 与 WinForms；固定尺寸窗口，不随 DPI 以外的设置拉伸。
- 运行中会话数依赖当前 DSH 版本的本地 `session/list` 接口；若接口不可用，左上角会保留上一次计数，而结束/重启前的保护会转为“无法确认会话状态”的警告并要求确认，不会静默放行。
- 浏览器关闭通过窗口消息完成（最多等待约 4 秒），多标签窗口可能关不干净；面板只关闭自己打开的独立应用窗口。
- API 服务状态依赖 DeepSeek 官方公开状态页；网络不可达或返回格式变化时显示「获取失败」，之后每 90 秒自动重试，也可点击状态词立即重试。
- 更新检查只提示版本，不执行升级；升级与回滚请按 DSH 自己的流程处理。
- 首次启动若本地没有可用的 npx 缓存，需要联网安装 DSH 包，耗时取决于网络。
- 「重启面板」依赖同目录的 `panel-launcher.vbs`；缺失时会提示无法重启。
- 面板自身版本号只在 `VERSION` 与提交信息中维护，界面不显示。

## 许可

MIT，见 [LICENSE](LICENSE)。
