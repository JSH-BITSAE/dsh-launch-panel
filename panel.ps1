<#
================================================================================
 DeepSeek Harness 图形控制面板
================================================================================
 一个独立的 WinForms 图形窗口。设计取向是「白底蓝黑」：系统标题栏保留
 深墨色，承载产品名并兼任可按住拖动的窗口把手；正文是白纸操作台，藏青墨色
 文字配单一强调色（DSH 蓝 #4D6BFE）、发丝分隔线与方角按钮。健康状态用语义色
 点缀，不再使用一排同质圆角卡片。Harness 服务以【完全无窗口】的后台进程运行，
 全程不出现任何终端黑框。

 分辨率与 DPI
   本进程显式声明 DPI 感知（SetProcessDPIAware），因此不再被 Windows 位图
   拉伸，中文笔画不再发虚。所有尺寸在 96 DPI 逻辑单位下设计，运行时按实际
   缩放因子换算，因此改缩放比例不会错位。

 窗口结构（单页，546×420 设计单位；字号不随宽度缩小）
   深色系统标题栏：DeepSeek Harness（按住可拖动）
   白色刊头：左侧为 DSH 运行状态（状态灯 + 大字 + PID / 运行时长）；
             右侧两行为 API服务状态+状态词 与 DSH版本：版本号
             （点击状态词立即刷新 API 状态，每 90 秒自动刷新且不显示加载中；
              点击版本号检查更新，只检查不升级）
   三块信息带：系统资源（CPU/内存/磁盘纵向）｜浏览器｜账户余额（刷新/充值）
   三行按钮：第一行 打开 Web UI / 重启面板（只重启面板，不动 DSH）
             第二行 重启 DSH
             第三行 结束 DSH（3）/ 结束 DSH 并关闭面板（7）
   右上角自绘最小化按钮（无系统 X，ControlBox=false）。

 Web UI 浏览器
   默认 Edge，可在信息带的“浏览器”块切到 Chrome；选择存入
   data\panel-settings.json，面板重启后沿用，只有手动点击浏览器选项才会改变。

 关闭行为
   右上角没有 X，也不提供任何系统关闭按钮（ControlBox=false）。
   关闭途径是次操作「结束并关闭 / 关闭面板」：先弹出二次确认，确认后
   停止服务并关闭面板；「结束 DSH」只停服务并关闭 Web UI，面板保持打开。非用户发起的关闭
   （任务管理器结束、系统关机）会直接停止服务后退出，不弹确认框，也不留下
   无主后台进程。没有托盘图标、没有最小化到托盘功能。

 安全
   API 密钥只在内存中读取用于签名请求，绝不写入日志、绝不在界面显示；
   余额查询在独立运行空间中完成，密钥不出现在任何命令行参数里。
================================================================================
#>

$ErrorActionPreference = 'Stop'

# ------------------------------------------------------------------ 程序集 --
# 必须在使用任何 WinForms / Drawing 类型之前加载，否则会抛
# "Unable to find type [System.Windows.Forms.Application]"。
# 注意：EnableVisualStyles 与下方配色表 $C 都依赖这两个程序集。
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

# --------------------------------------------------------------- DPI 感知 --
# 必须在创建任何窗口之前调用。若不调用，本进程拿到的是被 1.25 倍缩小后的
# 虚拟坐标（1920x1080 屏幕报成 1536x864），Windows 再把成品位图拉伸放大，
# 结果就是中文笔画发虚。声明之后坐标为物理像素，文字清晰锐利。
if (-not ('Dsh.Win32' -as [type])) {
    Add-Type -Namespace Dsh -Name Win32 -MemberDefinition @'
[DllImport("user32.dll", CharSet=CharSet.Unicode)]
public static extern IntPtr FindWindow(string lpClassName, string lpWindowName);
[DllImport("user32.dll")]
public static extern bool SetForegroundWindow(IntPtr hWnd);
[DllImport("user32.dll")]
public static extern bool IsIconic(IntPtr hWnd);
[DllImport("user32.dll")]
public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
[DllImport("user32.dll")]
public static extern bool SetProcessDPIAware();
[DllImport("user32.dll")]
public static extern IntPtr GetDC(IntPtr hWnd);
[DllImport("gdi32.dll")]
public static extern int GetDeviceCaps(IntPtr hdc, int index);
[DllImport("user32.dll")]
public static extern int ReleaseDC(IntPtr hWnd, IntPtr hdc);
[DllImport("dwmapi.dll")]
public static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int attrValue, int attrSize);
'@
}

# 性能采样：系统 CPU 时间、物理内存、进程树枚举。全部是轻量 Win32 调用，
# 不碰 WMI/CIM，因此可以安全地每 3 秒在 UI 线程跑一次。
if (-not ('DshPerf' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class DshPerf {
    [DllImport("kernel32.dll", SetLastError=true)]
    public static extern bool GetSystemTimes(out ulong idleTime, out ulong kernelTime, out ulong userTime);

    [StructLayout(LayoutKind.Sequential)]
    public struct MEMORYSTATUSEX {
        public uint dwLength;
        public uint dwMemoryLoad;
        public ulong ullTotalPhys;
        public ulong ullAvailPhys;
        public ulong ullTotalPageFile;
        public ulong ullAvailPageFile;
        public ulong ullTotalVirtual;
        public ulong ullAvailVirtual;
        public ulong ullAvailExtendedVirtual;
    }
    [DllImport("kernel32.dll", SetLastError=true)]
    public static extern bool GlobalMemoryStatusEx(ref MEMORYSTATUSEX lpBuffer);

    [StructLayout(LayoutKind.Sequential, CharSet=CharSet.Unicode)]
    public struct PROCESSENTRY32 {
        public uint dwSize;
        public uint cntUsage;
        public uint th32ProcessID;
        public IntPtr th32DefaultHeapID;
        public uint th32ModuleID;
        public uint cntThreads;
        public uint th32ParentProcessID;
        public int pcPriClassBase;
        public uint dwFlags;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst=260)]
        public string szExeFile;
    }
    [DllImport("kernel32.dll", SetLastError=true, CharSet=CharSet.Unicode)]
    public static extern IntPtr CreateToolhelp32Snapshot(uint dwFlags, uint th32ProcessID);
    [DllImport("kernel32.dll", SetLastError=true, CharSet=CharSet.Unicode)]
    public static extern bool Process32First(IntPtr hSnapshot, ref PROCESSENTRY32 lppe);
    [DllImport("kernel32.dll", SetLastError=true, CharSet=CharSet.Unicode)]
    public static extern bool Process32Next(IntPtr hSnapshot, ref PROCESSENTRY32 lppe);
    [DllImport("kernel32.dll", SetLastError=true)]
    public static extern bool CloseHandle(IntPtr hObject);
    public const uint TH32CS_SNAPPROCESS = 0x00000002;
}
'@
}

try { [void][Dsh.Win32]::SetProcessDPIAware() } catch { }

# 实际缩放因子（logical -> physical）。96 DPI = 1.0；本机 125% = 1.25。
$script:Scale = 1.0
try {
    $hdc = [Dsh.Win32]::GetDC([IntPtr]::Zero)
    $dpi = [Dsh.Win32]::GetDeviceCaps($hdc, 88)
    [void][Dsh.Win32]::ReleaseDC([IntPtr]::Zero, $hdc)
    if ($dpi -gt 0) { $script:Scale = [double]$dpi / 96.0 }
} catch { }

# 设计单位（96 DPI 逻辑单位）-> 物理像素
function S {
    param([double]$V)
    return [int][Math]::Round($V * $script:Scale)
}

# 现代控件外观。必须在创建任何控件之前调用。
[System.Windows.Forms.Application]::EnableVisualStyles()
[System.Windows.Forms.Application]::SetCompatibleTextRenderingDefault($false)

# ---------------------------------------------------------------- 路径与常量 --
# 面板根目录 = 脚本所在目录（可用环境变量 DSH_PANEL_ROOT 覆盖）。
$script:Root       = $(
    $candidate = $env:DSH_PANEL_ROOT
    if (-not $candidate) { $candidate = Split-Path -Parent $PSCommandPath }
    $candidate.TrimEnd('\')
)
# Node.js：先找 PATH，再找常见安装位置；可用环境变量 DSH_NODE 指定。
$script:NodeExe    = $(
    $candidates = @(
        $env:DSH_NODE
        (Get-Command -Name node.exe -ErrorAction SilentlyContinue | Select-Object -First 1).Source
        (Join-Path ${env:ProgramFiles} 'nodejs\node.exe')
        (Join-Path ${env:ProgramW6432} 'nodejs\node.exe')
    )
    ($candidates | Where-Object { $_ -and (Test-Path -LiteralPath $_) } | Select-Object -First 1)
)
if (-not $script:NodeExe) { $script:NodeExe = 'node.exe' }
$script:NpxCli     = ''
if ($script:NodeExe -ne 'node.exe') {
    $script:NpxCli = Join-Path (Split-Path -Parent $script:NodeExe) 'node_modules\npm\bin\npx-cli.js'
}
$script:ServiceCmd = Join-Path $script:Root 'service.cmd'
$script:Workspace  = Join-Path $script:Root 'workspace'
$script:DshHome    = Join-Path $script:Root 'data'
$script:LogDir     = Join-Path $script:Root 'logs'
# 面板自身日志与服务输出日志必须分离：
# service.cmd 用 ">" 重定向会清空并独占 SvcLogFile，若与面板日志同名，
# 面板日志会在服务启动瞬间被覆盖，且两边抢同一文件句柄。
$script:LogFile    = Join-Path $script:LogDir 'panel.log'
$script:SvcLogFile = Join-Path $script:LogDir 'panel-service.log'
$script:CredFile   = Join-Path $script:DshHome '.credentials.yaml'
$script:IcoFile    = Join-Path $script:Root 'harness.ico'
$script:TopUpUrl   = 'https://platform.deepseek.com/top_up'
# Web UI 用 Edge 应用模式打开时使用的**专用** Edge 配置目录。
# 必须是专用目录（不能与用户日常 Edge 共用），否则 Edge 单例机制会把 --app
# 并进已运行的实例、开不出独立窗口（实测，见 P26）。放在面板根目录下。
$script:AppProfileDir = Join-Path $script:Root 'edge-app-profile'

# Web UI 浏览器二选一：edge / chrome。选择保存在 data\panel-settings.json，
# 面板重启后沿用上次；只有用户点击浏览器块的选项才会改写。
$script:SettingsFile = Join-Path $script:DshHome 'panel-settings.json'
$script:WebBrowser   = 'edge'
$script:Port       = 3080
$script:WinTitle   = 'DeepSeek Harness'

# Web UI 应用窗口的标题以 "DeepSeek Harness" 结尾（前面可能有会话名）。
# 不能只用子串：普通 Edge/Chrome 窗口的标题常是
# "DeepSeek Harness智能体 - DeepSeek 和另外 3 个页面 - 个人 - Microsoft Edge"，
# 子串匹配会在开机/重启后把普通窗口当成 Web UI，导致自动打开被跳过（2026-12-13 实测）。
$script:WebUiTitlePattern = 'DeepSeek\s+Harness\s*$'

# 余额自动刷新间隔（秒）
$script:BalanceInterval = 90
# API 服务状态自动刷新间隔（秒）
$script:DsStatusInterval = 90

# 配色（白底蓝黑：白纸操作台 + 藏青墨色文字 + 单一 DSH 蓝强调；状态色只表达健康度）
$C = @{
    Paper       = [System.Drawing.Color]::FromArgb(255,255,255)   # 白纸主底
    Surface     = [System.Drawing.Color]::FromArgb(244,247,252)   # 次级按钮底色（冷雾白）
    Ink         = [System.Drawing.Color]::FromArgb(15,27,45)      # 藏青墨色：主文字与终局按钮
    InkSoft     = [System.Drawing.Color]::FromArgb(30,45,68)      # 墨色按钮悬停
    Line        = [System.Drawing.Color]::FromArgb(223,229,238)   # 发丝线
    TextMain    = [System.Drawing.Color]::FromArgb(15,27,45)
    TextSub     = [System.Drawing.Color]::FromArgb(85,101,124)
    TextMute    = [System.Drawing.Color]::FromArgb(107,122,144)
    White       = [System.Drawing.Color]::White
    Accent      = [System.Drawing.Color]::FromArgb(77,107,254)    # DSH 品牌蓝
    AccentDeep  = [System.Drawing.Color]::FromArgb(56,82,224)
    AccentSoft  = [System.Drawing.Color]::FromArgb(238,241,255)
    Green       = [System.Drawing.Color]::FromArgb(20,138,74)
    UsageGreen  = [System.Drawing.Color]::FromArgb(20,138,74)
    Amber       = [System.Drawing.Color]::FromArgb(166,106,18)
    Gray        = [System.Drawing.Color]::FromArgb(120,132,150)
    Danger      = [System.Drawing.Color]::FromArgb(178,56,47)
    DangerDeep  = [System.Drawing.Color]::FromArgb(154,44,37)     # 红底按钮悬停
    DangerSoft  = [System.Drawing.Color]::FromArgb(253,244,243)
    HoverMist   = [System.Drawing.Color]::FromArgb(234,240,250)   # 刊头浅色悬停
}

$script:FontName    = 'Microsoft YaHei UI'

# ---------------------------------------------------------------- 运行状态 --
# svcProc   : 本面板启动的服务进程对象（外部接管时为 $null）
# svcPid    : 服务进程 PID
# svcStart  : 服务启动时间
# webUrl    : 带 token 的完整访问地址
# managed   : 服务是否由本面板启动（决定能否读取到本次 token）
# uiState   : run / start / stop
# webUiPhase: 服务进程已监听、但 Web UI 面板还没真正打开时的中间态
#             waiting（等 token）/ opening（正在开窗口）/ ready（超时未开）/ idle
# webUiReconnectPending: 本次服务启动来自「重启 DSH」；旧 Web UI 窗口若仍在，
#             保留窗口、由页面凭持久 Cookie 自动重连，不关闭也不重新打开
$script:svcProc      = $null
$script:svcPid       = 0
$script:svcStart     = $null
$script:webUrl       = $null
$script:managed      = $false
$script:uiState      = 'start'
$script:webUiPhase   = 'idle'
$script:webUiPhaseStarted = $null
$script:webUiLaunchDone   = $false
$script:webUiReconnectPending = $false
$script:startupStartedAt = $null
$script:startupElapsed   = 0
$script:startupStage     = ''
$script:startupFailed    = $false
$script:startupPending   = $false
$script:lastDotState     = ''
$script:dshVersion       = '未知'
$script:verState         = 'idle'
$script:verLatest        = $null
$script:verPs            = $null
$script:verRs            = $null
$script:verAsync         = $null
$script:dsStatusState    = 'pending'
$script:dsStatusDetail   = '正在获取 DeepSeek 官方状态…'
$script:dsStatusTipText  = ''
$script:dsPs             = $null
$script:dsRs             = $null
$script:dsAsync          = $null
# 左上角「运行中会话数」：后台静默轮询，不阻塞 UI；警告弹窗另用同步检测。
$script:runningSessionCount = 0
$script:sessPollIntervalMs  = 3000
$script:sessLastPollTick    = 0
$script:sessPollGen         = 0
$script:sessAsyncGen        = 0
$script:sessPollError       = ''
$script:sessPs              = $null
$script:sessRs              = $null
$script:sessAsync           = $null
$script:perfLastSample   = $null
$script:perfSysPrev      = $null
$script:perfProcPrev     = @{}
$script:perfCores        = [Environment]::ProcessorCount
$script:perfCpuTotal     = $null
$script:perfCpuDsh       = $null
$script:perfMemTotal     = $null
$script:perfMemDshGB     = $null
$script:perfMemDshPct    = $null
$script:perfDiskTotal    = $null
$script:perfDiskDshGB    = $null
$script:perfDiskDshPct   = $null
$script:diskFootprintBytes = $null
$script:diskScanPs       = $null
$script:diskScanRs       = $null
$script:diskScanAsync    = $null
$script:balanceState = 'idle'
$script:balRefreshing = $false
$script:balMsg       = $null
$script:balPs        = $null
$script:balRs        = $null
$script:balAsync     = $null
$script:exiting      = $false

# 需要平滑过渡的控件登记表（控件 -> 目标 Hover 值），由 16ms 动画定时器推进
$script:AnimTargets  = @{}

# ============================================================== 工具函数 ==

function Write-Log {
    param([string]$Message)
    try {
        if (-not (Test-Path -LiteralPath $script:LogDir)) {
            New-Item -ItemType Directory -Path $script:LogDir -Force | Out-Null
        }
        $line = '[{0}] {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Message
        Add-Content -LiteralPath $script:LogFile -Value $line -Encoding UTF8
    } catch { }
}

# 找出监听 3080 端口的进程 PID；未运行返回 0
function Get-ServicePid {
    try {
        $conn = Get-NetTCPConnection -LocalPort $script:Port -State Listen -ErrorAction SilentlyContinue |
                Select-Object -First 1
        if ($conn) { return [int]$conn.OwningProcess }
    } catch { }
    return 0
}

# 轻量端口探测（2026-11-09 新增）。
#
# 为什么需要它：Get-ServicePid 里的 Get-NetTCPConnection 在本机实测单次要
# **350~930 ms**，而且几乎不耗 CPU（是在等 WMI/DCOM）。它原来被 Update-Ui 每
# 3 秒调用一次，直接把 UI 线程按住半秒多：panel.log 里那段
#   「UI 线程卡顿 531~734 ms」每 3 秒出现一次，就是它。
#
# 后果（用户实测）：点击任务栏图标时，若正好落在这半秒多的阻塞窗口里，窗口
# 就来不及处理，表现为"点了没反应 + 系统提示音"，平均每 5 次左右出现一次，
# 且与点击快慢无关（阻塞是定时发生的，不是由点击触发的）。
#
# 本函数只用 GetActiveTcpListeners 读内核里的监听表，实测约 11 ms，不阻塞。
function Test-HarnessListening {
    try {
        $eps = [System.Net.NetworkInformation.IPGlobalProperties]::GetIPGlobalProperties().GetActiveTcpListeners()
        foreach ($ep in $eps) {
            if ($ep.Port -eq [int]$script:Port) { return $true }
        }
    } catch { }
    return $false
}

# 进程是否还活着：用 .NET 直接查，避免 Get-Process 的命令开销（约 1 ms）
function Test-PidAlive {
    param([int]$ProcessId)
    if ($ProcessId -le 0) { return $false }
    try { $null = [System.Diagnostics.Process]::GetProcessById($ProcessId); return $true } catch { return $false }
}

# 最近一次启动的 Web UI 访问地址候选（新的在前）。
# DSH 的启动令牌每个进程不同，且只打印在它自己的标准输出里：
#   - 面板经 service.cmd 启动：输出在 logs\panel-service.log（每次截断重写）；
#   - 插件页「立即重启」等方式绕过 service.cmd 重新拉起 DSH：输出追加在
#     DSH_HOME\logs\plugin-manager-restart.log，panel-service.log 不会更新。
# 只采信不早于当前服务进程启动时间（svcStart 前 1 秒）写过的日志，
# 避免面板刚拉起新服务时误读上一轮残留的旧令牌。
function Get-WebUiUrlCandidates {
    $result = New-Object System.Collections.ArrayList
    # token 是 base64url 编码，字符集为 A-Za-z0-9 加上 '-' 和 '_'，且可能以 '-' 开头。
    $pattern = 'http://127\.0\.0\.1:' + [regex]::Escape([string]$script:Port) + '/\?token=[A-Za-z0-9_\-]+'
    $cutoff = $null
    if ($script:svcStart) {
        try { $cutoff = ([datetime]$script:svcStart).AddSeconds(-1) } catch { $cutoff = $null }
    }
    $entries = @()
    foreach ($f in @($script:SvcLogFile, (Join-Path $script:DshHome 'logs\plugin-manager-restart.log'))) {
        try {
            if (-not (Test-Path -LiteralPath $f)) { continue }
            $fi = Get-Item -LiteralPath $f
            if ($fi.Length -le 0) { continue }
            if ($cutoff -and $fi.LastWriteTime -lt $cutoff) { continue }
            $m = Select-String -LiteralPath $f -Pattern $pattern -AllMatches
            if (-not $m) { continue }
            $url = ($m | Select-Object -Last 1).Matches[0].Value
            if ($url) { $entries += [PSCustomObject]@{ Url = $url; Time = $fi.LastWriteTime } }
        } catch { }
    }
    foreach ($e in @($entries | Sort-Object -Property Time -Descending)) {
        if (-not $result.Contains($e.Url)) { [void]$result.Add($e.Url) }
    }
    if ($script:webUrl -and -not $result.Contains($script:webUrl)) { [void]$result.Add($script:webUrl) }
    return @($result)
}

# 解析最近一次带 token 的访问地址（新的日志来源优先）
function Get-UrlFromLog {
    $candidates = @(Get-WebUiUrlCandidates)
    if ($candidates.Count -gt 0) { return $candidates[0] }
    return $null
}

# 读取服务日志末尾（只读，最多 8 KB）。启动阶段每秒调用一次，不会碰定时器；
# 用 FileShare.ReadWrite 打开，避免与 cmd 的 ">" 重定向抢句柄。
function Get-ServiceLogTail {
    param([int]$MaxBytes = 8192)
    try {
        if (-not (Test-Path -LiteralPath $script:SvcLogFile)) { return '' }
        $fs = [System.IO.File]::Open($script:SvcLogFile, [System.IO.FileMode]::Open,
                                     [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
        try {
            $len = $fs.Length
            if ($len -le 0) { return '' }
            $readLen = [int][Math]::Min([long]$MaxBytes, $len)
            [void]$fs.Seek(-$readLen, [System.IO.SeekOrigin]::End)
            $buf = New-Object byte[] $readLen
            $read = $fs.Read($buf, 0, $readLen)
            if ($read -le 0) { return '' }
            return [System.Text.Encoding]::UTF8.GetString($buf, 0, $read)
        } finally { $fs.Dispose() }
    } catch { return '' }
}

# 把服务日志映射成一句人话。不要显示原始日志：插件噪声/远端错误会把人吓到。
function Get-StartupStage {
    if ($script:webUrl) { return '正在打开界面…' }
    $text = (Get-ServiceLogTail).TrimStart([char]0xFEFF).Trim()
    if ($text -match 'dsh web:') { return '正在读取访问令牌…' }
    if ($text -match 'server control connection online') { return '正在连接本地服务…' }
    if ($text.Length -gt 0) { return '正在加载配置与插件…' }
    return '正在启动服务进程…'
}

# 只在启动过程中调用（serviceStartTimer → Update-HarnessStartup 里），不要放进 3 秒定时器。
function Update-StartupStatus {
    if (-not $script:startupStartedAt) { return }
    $script:startupElapsed = [int]((Get-Date) - $script:startupStartedAt).TotalSeconds
    $stage = Get-StartupStage
    if ($stage -ne $script:startupStage) {
        $script:startupStage = $stage
        Write-Log ('启动状态: ' + $stage)
    }
}

function Format-Uptime {
    param([datetime]$Since)
    try {
        $ts = (Get-Date) - $Since
        if ($ts.TotalDays -ge 1)   { return ('{0}天{1}时' -f [int]$ts.TotalDays, $ts.Hours) }
        if ($ts.TotalHours -ge 1)  { return ('{0}时{1}分' -f [int]$ts.TotalHours, $ts.Minutes) }
        if ($ts.TotalMinutes -ge 1){ return ('{0}分钟' -f [int]$ts.TotalMinutes) }
        return ('{0}秒' -f [int]$ts.TotalSeconds)
    } catch { return '—' }
}

# 线程安全地回到 UI 线程执行
function Invoke-Ui {
    param([scriptblock]$Action)
    try {
        if ($script:form -and $script:form.IsHandleCreated -and $script:form.InvokeRequired) {
            $script:form.Invoke($Action) | Out-Null
        } elseif ($script:form -and $script:form.IsHandleCreated) {
            & $Action
        }
    } catch { }
}

function Get-CurrencySymbol {
    param([string]$Code)
    if ($Code -eq 'CNY') { return '¥' }
    if ($Code -eq 'USD') { return '$' }
    return "$Code "
}

# 从 service.cmd 的版本锁反查当前 DSH 版本；只读一次，不调用 dsh/npm。
function Get-DshVersion {
    try {
        if (-not (Test-Path -LiteralPath $script:ServiceCmd)) { return '未知' }
        $svc = [System.IO.File]::ReadAllText($script:ServiceCmd, [System.Text.Encoding]::ASCII)
        if ($svc -match 'set\s+"PINNED=([0-9a-fA-F]+)"') {
            $hash = $Matches[1]
            $pj = Join-Path $script:Root ('npm-cache\_npx\' + $hash + '\node_modules\@deepseek-ai\dsh\package.json')
            if (Test-Path -LiteralPath $pj) {
                try {
                    $o = Get-Content -LiteralPath $pj -Raw | ConvertFrom-Json
                    if ($o.version) { return [string]$o.version }
                } catch { }
            }
        }
        if ($svc -match '@deepseek-ai/dsh@([0-9]+\.[0-9]+\.[0-9]+(?:-[0-9A-Za-z\.\-]+)?)') {
            return $Matches[1]
        }
    } catch { }
    return '未知'
}

function Get-UsageColor {
    param([double]$Percent)
    if ($Percent -ge 85) { return $C.Danger }
    if ($Percent -ge 60) { return $C.Amber }
    return $C.UsageGreen
}

# 以服务监听 PID 为根，用 Toolhelp 快照展开整棵 DSH 进程树。
# 不调用 WMI/CIM，单次约几毫秒，可以放在 3 秒状态轮询里。
function Get-DshProcessTreePids {
    param([int]$RootPid)
    $set = New-Object 'System.Collections.Generic.HashSet[int]'
    if ($RootPid -le 0) { return ,$set }

    $parent = @{}
    $snap = [DshPerf]::CreateToolhelp32Snapshot([DshPerf]::TH32CS_SNAPPROCESS, 0)
    if ($snap -eq [IntPtr]::Zero -or $snap -eq [IntPtr](-1)) { return ,$set }
    try {
        $entry = New-Object 'DshPerf+PROCESSENTRY32'
        $entry.dwSize = [System.Runtime.InteropServices.Marshal]::SizeOf($entry)
        $ok = [DshPerf]::Process32First($snap, [ref]$entry)
        while ($ok) {
            $parent[[int]$entry.th32ProcessID] = [int]$entry.th32ParentProcessID
            $ok = [DshPerf]::Process32Next($snap, [ref]$entry)
        }
    } finally {
        [void][DshPerf]::CloseHandle($snap)
    }

    [void]$set.Add($RootPid)
    $queue = New-Object System.Collections.Queue
    $queue.Enqueue($RootPid)
    while ($queue.Count -gt 0) {
        $current = [int]$queue.Dequeue()
        foreach ($kv in $parent.GetEnumerator()) {
            if ($kv.Value -eq $current -and -not $set.Contains([int]$kv.Key)) {
                [void]$set.Add([int]$kv.Key)
                $queue.Enqueue([int]$kv.Key)
            }
        }
    }
    return ,$set
}

function Update-ResourceMetrics {
    try {
        $now = Get-Date

        # 系统 CPU 时间（kernel 包含 idle；total = kernel + user）
        [uint64]$idle = 0; [uint64]$kernel = 0; [uint64]$user = 0
        $sysOk = [DshPerf]::GetSystemTimes([ref]$idle, [ref]$kernel, [ref]$user)

        # 物理内存
        $mem = New-Object 'DshPerf+MEMORYSTATUSEX'
        $mem.dwLength = [System.Runtime.InteropServices.Marshal]::SizeOf($mem)
        $memOk = [DshPerf]::GlobalMemoryStatusEx([ref]$mem)
        if ($memOk -and $mem.ullTotalPhys -gt 0) {
            $used = [double]$mem.ullTotalPhys - [double]$mem.ullAvailPhys
            $script:perfMemTotal = [Math]::Round($used * 100.0 / [double]$mem.ullTotalPhys, 0)
        }

        # DSH 服务进程树（不含面板自身）
        $tree = Get-DshProcessTreePids $script:svcPid
        $dshMem = [double]0
        $dshCpuSec = [double]0
        $cpuNow = @{}
        foreach ($procId in $tree) {
            try {
                $p = Get-Process -Id $procId -ErrorAction Stop
                $dshMem += [double]$p.WorkingSet64
                $t = [double]$p.TotalProcessorTime.TotalSeconds
                $cpuNow[$procId] = $t
                if ($script:perfProcPrev.ContainsKey($procId)) {
                    $d = $t - [double]$script:perfProcPrev[$procId]
                    if ($d -gt 0) { $dshCpuSec += $d }
                }
            } catch { }
        }
        $script:perfProcPrev = $cpuNow

        if ($tree.Count -gt 0 -and $memOk -and $mem.ullTotalPhys -gt 0) {
            $script:perfMemDshGB  = [Math]::Round($dshMem / 1GB, 1)
            $script:perfMemDshPct = [Math]::Round($dshMem * 100.0 / [double]$mem.ullTotalPhys, 0)
        } else {
            $script:perfMemDshGB  = $null
            $script:perfMemDshPct = $null
        }

        if ($sysOk -and $script:perfSysPrev -and $script:perfLastSample) {
            $elapsed = ($now - $script:perfLastSample).TotalSeconds
            $totalDelta = [double]($kernel - [uint64]$script:perfSysPrev.Kernel) +
                          [double]($user   - [uint64]$script:perfSysPrev.User)
            $idleDelta  = [double]($idle - [uint64]$script:perfSysPrev.Idle)
            if ($totalDelta -gt 0) {
                $cpu = (1.0 - $idleDelta / $totalDelta) * 100.0
                if ($cpu -lt 0) { $cpu = 0 } elseif ($cpu -gt 100) { $cpu = 100 }
                $script:perfCpuTotal = [Math]::Round($cpu, 0)
            }
            if ($elapsed -gt 0 -and $script:perfCores -gt 0 -and $tree.Count -gt 0) {
                $dsh = $dshCpuSec / ($elapsed * $script:perfCores) * 100.0
                if ($dsh -lt 0) { $dsh = 0 } elseif ($dsh -gt 100) { $dsh = 100 }
                $script:perfCpuDsh = [Math]::Round($dsh, 0)
            } else {
                $script:perfCpuDsh = $null
            }
        } else {
            $script:perfCpuDsh = $null
        }
        if ($sysOk) {
            $script:perfSysPrev = @{ Idle = [double]$idle; Kernel = [double]$kernel; User = [double]$user }
            $script:perfLastSample = $now
        }

        # D: 容量使用率；DSH 占用量来自启动时的后台扫描
        try {
            $di = New-Object System.IO.DriveInfo -ArgumentList $script:Root.Substring(0, 3)
            if ($di.TotalSize -gt 0) {
                $script:perfDiskTotal = [Math]::Round(
                    ([double]$di.TotalSize - [double]$di.AvailableFreeSpace) * 100.0 / [double]$di.TotalSize, 0)
                if ($script:diskFootprintBytes -and $script:diskFootprintBytes -gt 0) {
                    $script:perfDiskDshGB  = [Math]::Round($script:diskFootprintBytes / 1GB, 1)
                    $script:perfDiskDshPct = [Math]::Round($script:diskFootprintBytes * 100.0 / [double]$di.TotalSize, 2)
                }
            }
        } catch { }
    } catch { }
}

# 扫描面板根目录的总大小（含 data / npm-cache / backups），只做一次。
# 目录可能有 5 GB 以上，必须放后台运行空间，不能在 UI 线程扫。
function Start-DiskUsageScan {
    if ($script:diskScanAsync -or $script:diskFootprintBytes) { return }
    $root = $script:Root.Replace("'", "''")
    $code = @'
$root = '__ROOT__'
$sum = [long]0
try {
    Get-ChildItem -LiteralPath $root -Recurse -Force -File -ErrorAction SilentlyContinue |
        ForEach-Object { $sum += $_.Length }
} catch { }
$sum
'@.Replace('__ROOT__', $root)
    try {
        $rs = [runspacefactory]::CreateRunspace()
        $rs.ApartmentState = 'MTA'
        $rs.Open()
        $ps = [powershell]::Create()
        $ps.Runspace = $rs
        [void]$ps.AddScript($code)
        $script:diskScanRs    = $rs
        $script:diskScanPs    = $ps
        $script:diskScanAsync = $ps.BeginInvoke()
    } catch {
        $script:diskScanAsync = $null
        Write-Log ('磁盘占用扫描启动失败: ' + $_.Exception.Message)
    }
}

function Receive-DiskUsageScan {
    if (-not $script:diskScanAsync) { return }
    if (-not $script:diskScanAsync.IsCompleted) { return }
    $out = $null
    try { $out = $script:diskScanPs.EndInvoke($script:diskScanAsync) } catch { }
    try { $script:diskScanPs.Dispose() } catch { }
    try { $script:diskScanRs.Close(); $script:diskScanRs.Dispose() } catch { }
    $script:diskScanPs    = $null
    $script:diskScanRs    = $null
    $script:diskScanAsync = $null
    try {
        $bytes = [long]($out | Select-Object -First 1)
        if ($bytes -gt 0) {
            $script:diskFootprintBytes = $bytes
            Write-Log ('DSH 磁盘占用: ' + [Math]::Round($bytes / 1GB, 2) + ' GB')
        }
    } catch { }
}

function Update-ResourceUi {
    if (-not $script:resLine) { return }
    try { $script:resLine.Invalidate() } catch { }

    if ($script:tipRes) {
        $cpuDsh = if ($null -ne $script:perfCpuDsh) { '{0:0}%' -f $script:perfCpuDsh } else { '—' }
        $cpuTot = if ($null -ne $script:perfCpuTotal) { '{0:0}%' -f $script:perfCpuTotal } else { '—' }
        $memDsh = if ($null -ne $script:perfMemDshGB) { '{0:0.0} GB / {1:0}%' -f $script:perfMemDshGB, $script:perfMemDshPct } else { '—' }
        $memTot = if ($null -ne $script:perfMemTotal) { '{0:0}%' -f $script:perfMemTotal } else { '—' }
        $diskDsh = if ($null -ne $script:perfDiskDshGB) { '{0:0.0} GB / {1:0.00}%' -f $script:perfDiskDshGB, $script:perfDiskDshPct }
                   elseif ($script:diskScanAsync) { '扫描中…' } else { '—' }
        $diskTot = if ($null -ne $script:perfDiskTotal) { '{0:0}%' -f $script:perfDiskTotal } else { '—' }
        $script:tipRes.SetToolTip($script:resLine,
            "格式：DSH/总`nCPU  $cpuDsh / $cpuTot`n内存  $memDsh / $memTot`n磁盘  $diskDsh / $diskTot")
    }
}

function New-Font {
    param(
        [double]$Size,
        [System.Drawing.FontStyle]$Style = [System.Drawing.FontStyle]::Regular,
        [string]$Family = $script:FontName
    )
    return New-Object System.Drawing.Font($Family, [float]$Size, $Style, [System.Drawing.GraphicsUnit]::Point)
}

# ============================================================== 服务控制 ==

function Start-HarnessService {
    <#
      以完全无窗口方式启动服务：
        cmd.exe /c "<面板根目录>\service.cmd"
      service.cmd 内部再拉起 node/npx/dsh，并把输出写入日志文件。

      为什么经由 cmd 而不是直接启动 node：
        Harness 的实际进程链是 cmd → node(npx) → cmd → node(dsh)，中间层
        子进程仍可能自行分配控制台。让 cmd.exe 以 CreateNoWindow 作为整棵
        进程树的根，从一开始就没有控制台，任何黑框都不会出现；同时我们
        持有这个根 PID，结束时 taskkill /T 能干净地清掉整棵树。
    #>
    # 端口已在监听（极少见的竞态/重复调用）：本次不再拉起，交给 Update-Ui 接管显示。
    if (Test-HarnessListening) { return $false }

    # 从这里到 Web UI 窗口真正出现之间，右上角不能显示“运行中”
    $script:webUiPhase        = 'waiting'
    $script:webUiPhaseStarted = $null
    $script:webUiLaunchDone   = $false

    $script:startupFailed = $false
    if (-not (Test-Path -LiteralPath $script:NodeExe)) {
        $script:startupFailed = $true
        $script:webUiPhase    = 'idle'
        [System.Windows.Forms.MessageBox]::Show("未找到 Node.js：`n$($script:NodeExe)",
            $script:WinTitle, 'OK', 'Error') | Out-Null
        return $false
    }
    if (-not (Test-Path -LiteralPath $script:ServiceCmd)) {
        $script:startupFailed = $true
        $script:webUiPhase    = 'idle'
        [System.Windows.Forms.MessageBox]::Show("未找到服务脚本：`n$($script:ServiceCmd)",
            $script:WinTitle, 'OK', 'Error') | Out-Null
        return $false
    }
    foreach ($d in @($script:Workspace, $script:LogDir)) {
        if (-not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
    }

    # 实时启动状态：从这里开始计时，1 秒轮询里更新阶段与秒数
    $script:startupStartedAt = Get-Date
    $script:startupElapsed   = 0
    $script:startupStage     = '正在启动服务进程…'

    # service.cmd 内部用 ">" 覆盖写日志，天然避免解析到上一次的旧 token
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName        = $env:ComSpec          # cmd.exe
    $psi.Arguments       = '/c "{0}"' -f $script:ServiceCmd
    $psi.WorkingDirectory = $script:Workspace
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow  = $true                 # 关键：整棵进程树都无控制台窗口
    $psi.WindowStyle     = [System.Diagnostics.ProcessWindowStyle]::Hidden

    try {
        $proc = [System.Diagnostics.Process]::Start($psi)
    } catch {
        $script:startupFailed = $true
        $script:startupStartedAt = $null
        $script:webUiPhase = 'idle'
        Write-Log ('服务启动失败: ' + $_.Exception.Message)
        [System.Windows.Forms.MessageBox]::Show("服务启动失败：`n$($_.Exception.Message)",
            $script:WinTitle, 'OK', 'Error') | Out-Null
        return $false
    }

    $script:svcProc  = $proc                     # 进程树根，用于整树结束
    $script:svcStart = $proc.StartTime
    $script:managed  = $true
    $script:webUrl   = $null

    # 非阻塞启动：进程拉起后立即返回，后续等待交给 serviceStartTimer（250ms）推进。
    # 这里绝不再用 Start-Sleep/DoEvents 的同步轮询——那会让 UI 线程每秒停顿一次。
    $script:startupPending = $true
    $script:serviceStartTimer.Start()
    return $true
}

# 启动轮询：每 250ms 由定时器在 UI 线程调用。只做轻量操作（约 11ms 的端口探测、
# 读日志尾、Update-Ui），不调阻塞性的 Get-NetTCPConnection，也不 Sleep。
function Update-HarnessStartup {
    if (-not $script:startupPending) {
        try { $script:serviceStartTimer.Stop() } catch { }
        return
    }
    if (-not $script:webUrl) { $script:webUrl = Get-UrlFromLog }
    Update-StartupStatus
    Update-Ui

    # 端口已监听且已从服务日志拿到本次访问令牌 → 启动成功
    if ($script:svcPid -ne 0 -and $script:webUrl) {
        Complete-HarnessStartup -Success
        return
    }

    $exited = $false
    try { if ($script:svcProc) { $exited = $script:svcProc.HasExited } } catch { $exited = $true }
    if ($exited -and -not (Test-HarnessListening)) {
        # 根进程已退出且端口没起来：启动失败
        Write-Log '服务启动后立即退出，详见日志'
        Complete-HarnessStartup -Failed
        return
    }

    $elapsed = 0
    if ($script:startupStartedAt) { $elapsed = ((Get-Date) - $script:startupStartedAt).TotalSeconds }
    if ($elapsed -ge 90) {
        if (Test-HarnessListening) {
            # 端口已起、只差令牌：仍按服务已启动收尾，令牌由 Open-WebUiWhenReady 最后再等一次
            if ($script:svcPid -eq 0) { $script:svcPid = Get-ServicePid }
            Write-Log '服务启动超时：端口已就绪但未解析到访问令牌'
            Complete-HarnessStartup -Success
        } else {
            Write-Log '服务启动失败或超时'
            Complete-HarnessStartup -Failed
        }
    }
}

function Complete-HarnessStartup {
    param([switch]$Success, [switch]$Failed)
    $script:startupPending = $false
    try { $script:serviceStartTimer.Stop() } catch { }
    $script:startupFailed = -not $Success
    if ($Success) {
        $rootPid = ''
        try { if ($script:svcProc) { $rootPid = $script:svcProc.Id } } catch { }
        # 启动计时保留到 Web UI 真正出现；按钮上的“启动中…Ns”要一直数到那时
        $script:startupStage     = ''
        # 服务已就绪，接下来是打开 Web UI 窗口；窗口出现前保持“启动中”
        $script:webUiPhase        = 'opening'
        $script:webUiPhaseStarted = Get-Date
        $script:webUiLaunchDone   = $false
        $script:uiState           = 'run'
        $script:sessLastPollTick  = 0        # 新服务就绪后立即发起第一次会话数轮询
        Write-Log ('服务已启动 PID=' + $script:svcPid + ' 根PID=' + $rootPid)
        # service.cmd 传了 --no-open，dsh 不会自行拉起浏览器页面；由面板负责打开。
        Write-Log '提示：服务以 --no-open 启动，不会自动打开 Web UI 页面；面板即将自动打开，也可点「打开 Web UI」'
        Update-Ui
        # 页面认证靠持久 Cookie，Web UI 自身带断线重连；所以「重启 DSH」时保留旧窗口，
        # 服务恢复后会直接重连，不需要关闭窗口或用新 token 重新打开。
        $reuseOpenWebUi = $false
        if ($script:webUiReconnectPending) {
            if (Test-WebUiPageOpen) {
                $reuseOpenWebUi = $true
                Write-Log 'Web UI 应用窗口保持打开，服务恢复后由页面自动重连（不关闭、不重新打开）'
            } else {
                Write-Log '重启前没有 Web UI 应用窗口，按新令牌打开'
            }
        }
        $script:webUiReconnectPending = $false
        if ($reuseOpenWebUi) {
            $script:webUiPhase        = 'idle'
            $script:webUiPhaseStarted = $null
            $script:webUiLaunchDone   = $false
        } else {
            # 冷启动/启动服务：旧应用窗口里的初始 token 已失效。若浏览器恢复了旧窗口，
            # Test-WebUiPageOpen 会误判“已打开”并跳过自动打开；先关掉它，再用新地址重开。
            if (Test-WebUiPageOpen) {
                Write-Log '启动前发现旧 Web UI 应用窗口，先关闭以便用新令牌重开'
                $null = Close-WebUiBrowser
            }
            $null = Open-WebUiWhenReady -ForceNew
        }
        Start-DiskUsageScan
        Update-Ui
    } else {
        $script:startupStartedAt = $null
        $script:webUiPhase       = 'idle'
        $script:webUiReconnectPending = $false
        $script:uiState          = 'stop'
        Start-DiskUsageScan
        Update-Ui
    }
}

function Stop-HarnessService {
    # 取消可能仍在进行的异步启动轮询
    $script:startupPending = $false
    try { $script:serviceStartTimer.Stop() } catch { }
    # 令旧的会话数轮询结果作废，并立刻把左上角计数归零
    $script:sessPollGen++
    $script:runningSessionCount = 0
    $portPid = Get-ServicePid
    $rootPid = 0
    try { if ($script:svcProc) { $rootPid = [int]$script:svcProc.Id } } catch { }

    if ($portPid -eq 0 -and $rootPid -eq 0) {
        $script:webUiPhase        = 'idle'
        $script:webUiPhaseStarted = $null
        $script:webUiLaunchDone   = $false
        $script:webUiReconnectPending = $false
        $script:startupStartedAt  = $null
        $script:startupElapsed    = 0
        return
    }

    # 只按 PID 精确结束，绝不用 /IM 镜像名（会误杀用户其他终端窗口）。
    # rootPid 是进程树的根 cmd，/T 会连带结束其下 node/npx/dsh 全部子进程；
    # portPid 兜底处理「服务非本面板启动、拿不到根 PID」的情况。
    foreach ($t in @($rootPid, $portPid)) {
        if ($t -ne 0) {
            # 必须用 *> $null 而非 2>&1：本脚本顶部设了 ErrorActionPreference='Stop'，
            # 而 PowerShell 5.1 会把原生命令的 stderr 逐行包成 ErrorRecord，
            # taskkill /T 结束子进程时会往 stderr 写内容 → 触发终止性异常。
            # 症状正是"服务已停成功、随后才弹 .NET 异常框"。
            $prevEap = $ErrorActionPreference
            $ErrorActionPreference = 'SilentlyContinue'
            try { & taskkill.exe /PID $t /T /F *> $null } catch { }
            $ErrorActionPreference = $prevEap
            Write-Log ('已结束进程树 PID=' + $t)
        }
    }

    # 等待端口释放且根进程退出，最多 10 秒
    for ($i = 0; $i -lt 20; $i++) {
        $rootGone = $true
        try { if ($script:svcProc -and -not $script:svcProc.HasExited) { $rootGone = $false } } catch { }
        if ((Get-ServicePid) -eq 0 -and $rootGone) { break }
        Start-Sleep -Milliseconds 500
    }

    $script:svcProc  = $null
    $script:svcPid   = 0
    $script:svcStart = $null
    $script:managed  = $false
    $script:webUrl   = $null
    $script:webUiPhase        = 'idle'
    $script:webUiPhaseStarted = $null
    $script:webUiLaunchDone   = $false
    $script:webUiReconnectPending = $false
    $script:startupStartedAt  = $null
    $script:startupElapsed    = 0
}

function Close-WebUiBrowser {
    <#
      关闭承载 Web UI 的浏览器窗口。

      === 为什么要改成 WM_CLOSE + 验证（2026-09-24 第 2 版）===
      第 1 版用 $p.CloseMainWindow() 并把返回后**一律**记为「已关闭」。
      实测（panel.log）：16:39:48 记录了「已关闭 Web UI 浏览器窗口」，
      但同一秒 Edge 又起了一个新窗口（该 msedge 进程启动时间 = 16:39:48），
      用户看到的现象就是「结束了但页面还在」——即 CloseMainWindow 返回了，
      窗口却并没有真的关掉。**所以必须改成：发 WM_CLOSE 到精确的窗口句柄，
      再轮询确认窗口是否真的消失，并把真实结果写日志。**

      === 匹配策略与安全护栏 ===
        Web UI 应用窗口标题是「<会话名> — DeepSeek Harness」，以
        'DeepSeek Harness' **结尾**。必须按结尾匹配，不能按子串：普通 Edge 窗口
        「DeepSeek Harness智能体 - DeepSeek 和另外 3 个页面 - 个人 - Microsoft Edge」
        也含这个子串，会被误认成 Web UI（误关或让自动打开跳过，2026-12-13 实测）。
        另有两类误伤风险，都必须排除：
          1) 多标签窗口：Edge 会把标题合并为「<当前页> 和另外 N 个页面 - …」，
             关掉会连带用户其余网页 → 标题含「和另外 N 个」则**跳过**。
          2) 面板自身：powershell 进程标题恰好也叫 'DeepSeek Harness'
             （拼路径时会出现该字样）→ 用**浏览器进程名白名单**排除。

      === 已知局限（写进日志，便于排查）===
        Edge 若开启了「关闭多个标签页前确认」，WM_CLOSE 会弹出确认框而
        窗口不会自行消失。这种情况下本函数会记录「未确认关闭」，
        而不是谎报成功。彻底解决需浏览器扩展或 DevTools 协议，成本高，暂不做。
    #>
    $browserNames = @('msedge', 'chrome', 'firefox', 'brave', 'opera', 'vivaldi', '360se', '360Chrome')

    # 发送 WM_CLOSE / 判断窗口是否还存在，需要 user32。
    # 同进程内重复 Add-Type 同名类型会报错，故先做存在性检查（同 P4 的做法）。
    if (-not ('DshClose.Win32' -as [type])) {
        Add-Type -Namespace DshClose -Name Win32 -MemberDefinition @'
[DllImport("user32.dll")]
public static extern bool IsWindow(IntPtr hWnd);
[DllImport("user32.dll", SetLastError=true)]
public static extern bool PostMessage(IntPtr hWnd, uint msg, IntPtr wParam, IntPtr lParam);
'@
    }
    $WM_CLOSE = 0x0010
    $targets = @()      # 待关闭窗口
    $skipped = 0        # 多标签窗口（跳过）

    # === 枚举方式：Get-Process + MainWindowTitle（**不要改回 FindWindowEx**）===
    #
    # 血泪教训（2026-09-24 第 4 版，实测决定性）：
    #   第 2 版曾用 `FindWindowEx(IntPtr.Zero, h, null, null)` 枚举全部顶层窗口，
    #   结果在面板运行环境里**恒返回 0 个窗口**（实测：顶层窗口总数=0），
    #   于是每次点击都走「未发现承载 Web UI 的浏览器窗口」分支，
    #   表现为**两个按钮都关不掉 Web UI**。
    #   而同一时刻 `Get-Process | ? MainWindowTitle` 能正确枚举到
    #   `msedge pid=… 标题=… — DeepSeek Harness`。
    #   结论：本环境只认 Get-Process 这条路径。**已实测对比，不要再换回去。**
    try {
        $procs = Get-Process -ErrorAction SilentlyContinue | Where-Object {
            $browserNames -contains $_.ProcessName
        }
        foreach ($p in $procs) {
            $title = ''
            $hwnd = [IntPtr]::Zero
            try { $title = [string]$p.MainWindowTitle } catch { continue }
            try { $hwnd = $p.MainWindowHandle } catch { }
            if ([string]::IsNullOrWhiteSpace($title)) { continue }
            if ($hwnd -eq [IntPtr]::Zero) { continue }
            # 护栏 2：只认“标题以 DeepSeek Harness 结尾”的应用窗口。
            # 普通浏览器窗口可能叫「DeepSeek Harness智能体 - DeepSeek 和另外 3 个页面 …」，
            # 用子串会把它当成 Web UI，既可能误关，也会让自动打开被错误跳过。
            if ($title -notmatch $script:WebUiTitlePattern) { continue }
            if ($title -match '和另外\s*\d+\s*个' -or $title -match 'and\s+\d+\s+more\s+page') {
                $skipped++
                continue
            }
            $targets += [PSCustomObject]@{ Hwnd = $hwnd; Pid = $p.Id; Proc = $p.ProcessName; Title = $title; Obj = $p }
        }
    } catch {
        Write-Log ('枚举浏览器窗口失败: ' + $_.Exception.Message)
    }

    if ($skipped -gt 0) {
        Write-Log ('有 ' + $skipped + ' 个浏览器窗口含 Web UI 但带其他标签页，已跳过（避免误关）')
    }
    if ($targets.Count -eq 0) {
        Write-Log '未发现承载 Web UI 的浏览器窗口（可能未打开，或为多标签窗口被跳过）'
        return 0
    }

    # 发送 WM_CLOSE 后**阻塞等待**窗口真正消失。
    #
    # 为什么必须阻塞（2026-09-24 第 3 版，用户实测结论）：
    #   用户报告「重新启动」能关掉 Web UI，但「结束 Harness」不能。
    #   两者的关闭逻辑是同一个函数，差别在**调用方之后做什么**：
    #     · Restart-Harness：关完 → 接着启动服务 → 面板继续运行，进程存活
    #     · Exit-WithStop  ：关完 → 立即 $script:form.Close() → **面板进程退出**
    #   Edge 收到 WM_CLOSE 后需要 1~3 秒做优雅关闭。若面板在这期间就退出，
    #   关闭流程被中断，窗口会重新出现，表现为「没关掉」。
    #   因此这里同步等窗口消失，最多等 MAX_WAIT_MS，再返回给调用方。
    $MAX_WAIT_MS = 4000
    $POLL_MS = 150
    foreach ($t in $targets) {
        Write-Log ('准备关闭 Web UI 窗口: ' + $t.Proc + ' pid=' + $t.Pid + ' | ' + $t.Title)
        [void][DshClose.Win32]::PostMessage($t.Hwnd, $WM_CLOSE, [IntPtr]::Zero, [IntPtr]::Zero)
    }

    $closed = 0
    $pending = $targets
    $waited = 0
    $usedFallback = $false
    while ($pending.Count -gt 0 -and $waited -lt $MAX_WAIT_MS) {
        Start-Sleep -Milliseconds $POLL_MS
        $waited += $POLL_MS
        $still = @()
        foreach ($t in $pending) {
            if ([DshClose.Win32]::IsWindow($t.Hwnd)) { $still += $t }
        }
        $gone = $pending.Count - $still.Count
        if ($gone -gt 0) {
            $closed += $gone
            Write-Log ('已确认关闭 ' + $gone + ' 个 Web UI 窗口（用时 ' + $waited + ' ms）')
        }
        $pending = $still
        if ($pending.Count -eq 0) { break }

        # 兜底（第 2 步）：WM_CLOSE 对某些浏览器窗口无效时，改用 Process.CloseMainWindow()。
        # 两条路径都试过仍关不掉，才认定为失败——避免"只发了一次指令就放弃"。
        if (-not $usedFallback -and $waited -ge 1200) {
            foreach ($t in $pending) {
                try {
                    $r = $t.Obj.CloseMainWindow()
                    Write-Log ('WM_CLOSE 未生效，改用 CloseMainWindow()（返回 ' + $r + '）: ' + $t.Proc + ' pid=' + $t.Pid)
                } catch {
                    Write-Log ('CloseMainWindow() 失败: ' + $_.Exception.Message)
                }
            }
            $usedFallback = $true
        } else {
            # 继续补发 WM_CLOSE
            foreach ($t in $pending) {
                [void][DshClose.Win32]::PostMessage($t.Hwnd, $WM_CLOSE, [IntPtr]::Zero, [IntPtr]::Zero)
            }
        }
    }

    if ($pending.Count -gt 0) {
        # 诚实记录：没有真正关掉，不要谎报成功
        foreach ($t in $pending) {
            Write-Log ('Web UI 窗口未能确认关闭（可能有「关闭多个标签页」确认框，或关闭被中断）: ' +
                $t.Proc + ' pid=' + $t.Pid + ' | ' + $t.Title)
        }
    }
    return $closed
}

function Test-WebUiPageOpen {
    <# 是否已有承载 Web UI 的**应用窗口**（用于避免重复开标签页）。
       只看标题以 DeepSeek Harness 结尾的窗口；普通浏览器窗口里的
       「DeepSeek Harness智能体 - DeepSeek …」不算，否则开机后自动打开会被误跳过。
       枚举方式必须是 Get-Process + MainWindowTitle —— 见 P23，FindWindowEx 在本环境恒为空。 #>
    try {
        $bn = @('msedge', 'chrome', 'firefox', 'brave', 'opera', 'vivaldi', '360se', '360Chrome')
        $hits = @(Get-Process -ErrorAction SilentlyContinue | Where-Object {
                $bn -contains $_.ProcessName -and $_.MainWindowTitle -match $script:WebUiTitlePattern
            })
        if ($hits.Count -eq 0) { return $false }
        Write-Log ('检测到 Web UI 应用窗口: ' + (($hits | ForEach-Object { $_.ProcessName + ' | ' + $_.MainWindowTitle }) -join '; '))
        return $true
    } catch {
        return $false
    }
}

function Update-WebUiPhase {
    <# 只在“服务已监听、Web UI 尚未确认打开”的窗口期使用。
       窗口检测只在这个阶段做，避免每 3 秒无意义枚举所有进程。 #>
    switch ($script:webUiPhase) {
        'waiting' { return 'waiting' }
        'opening' {
            if ($script:webUiLaunchDone -and (Test-WebUiPageOpen)) {
                $script:webUiPhase = 'idle'
                $script:webUiPhaseStarted = $null
                $script:webUiLaunchDone = $false
                return 'idle'
            }
            if ($script:webUiPhaseStarted -and
                ((Get-Date) - $script:webUiPhaseStarted).TotalSeconds -ge 30) {
                $script:webUiPhase = 'ready'
                $script:webUiPhaseStarted = $null
                return 'ready'
            }
            return 'opening'
        }
        'ready' {
            if (Test-WebUiPageOpen) {
                $script:webUiPhase = 'idle'
                $script:webUiPhaseStarted = $null
                $script:webUiLaunchDone = $false
                return 'idle'
            }
            return 'ready'
        }
        default { return 'idle' }
    }
}

function Open-WebUiWhenReady {
    <#
      打开 Web UI：等令牌地址就绪，且**已打开则跳过**；用所选浏览器（Edge / Chrome）
      的**应用模式**打开成独立窗口。

      -ForceNew：服务刚由面板启动时用。此时任何已存在的应用窗口都是旧 token，
      必须忽略“已打开”判断、重新开一个；否则旧窗口会让自动打开直接跳过。

      === 为什么用「应用模式 + 独立配置目录」（2026-09-24 第 5 版，实测结论）===
      用户要求"启动时与点重启后都自动打开"，且"停止/重启时要能自动关闭"。
      但 Windows 无法单独关闭一个浏览器**标签页**，只能关整个窗口。
      若用户把 Web UI 和别的网页放在同一窗口（标题会变成
      「… 和另外 N 个页面 - …」），自动关闭就会跳过，否则会误关用户其他网页。

      实测（本机）：
        * `msedge --app=<url>` 打开的是**独立窗口**，标题恰好是 `DeepSeek Harness`
          （无「和另外 N 个」），因此可被 Close-WebUiBrowser 稳定选中并关闭。
        * Chrome 的 `--app` 行为相同（2026-12-13 实测，窗口标题即页面标题）。
        * 但**必须**同时给 `--user-data-dir`：用默认配置时浏览器的单例机制会把
          `--app` 并进**已运行的那个进程**（实测未产生独立窗口）。
        * 用独立配置无功能损失：DSH 靠 URL 里的 token 认证，不依赖浏览器登录态。
        * 实测独立配置的 app 窗口可开、可关、可重开。

      === 为什么还要等令牌 ===
      dsh 启动后才把带 token 的地址写进 panel-service.log，而 service.cmd 用
      `>` 重定向、启动瞬间会截断该文件。若立刻读可能拿到上一次的失效地址，
      故轮询等待（最多 20×500ms）。
    #>
    param([switch]$ForceNew)
    if (-not $ForceNew -and (Test-WebUiPageOpen)) {
        Write-Log 'Web UI 页面已打开，跳过自动打开（避免重复标签页）'
        $script:webUiPhase        = 'idle'
        $script:webUiPhaseStarted = $null
        return $true
    }
    for ($i = 0; $i -lt 20; $i++) {
        $u = Get-UrlFromLog
        if ($u) {
            $script:webUrl = $u
            try {
                # 成功与回退都在 Start-WebUiBrowser 内部写日志
                if (-not (Start-WebUiBrowser -Url $u)) {
                    # 交给了系统默认浏览器，没有可检测的应用窗口
                    $script:webUiPhase        = 'ready'
                    $script:webUiPhaseStarted = $null
                }
            } catch {
                Write-Log ('自动打开 Web UI 失败，回退默认浏览器: ' + $_.Exception.Message)
                $script:webUiPhase = 'ready'
                $script:webUiPhaseStarted = $null
                try { Start-Process $u } catch { }
            }
            return $true
        }
        Start-Sleep -Milliseconds 500
    }
    Write-Log '自动打开 Web UI 失败：等待令牌地址超时（服务可能仍在初始化，请点「打开 Web UI」重试）'
    $script:webUiPhase        = 'ready'
    $script:webUiPhaseStarted = $null
    return $false
}

function Invoke-StartHarness {
    param([switch]$ReconnectWebUi)
    # 「启动服务」（停止态）与「重启 DSH」（运行态）共用的启动逻辑。
    #
    # 异步：Start-HarnessService 只负责拉起进程并返回；端口/令牌等待、打开 Web UI、
    # 失败收尾全部由 serviceStartTimer → Update-HarnessStartup 推进，UI 线程不 Sleep。
    # 自动打开 Web UI 由面板负责（service.cmd 传 --no-open）。
    # -ReconnectWebUi：「重启 DSH」专用；旧 Web UI 窗口仍在时保留窗口，等服务恢复后页面自行重连。
    $script:webUiReconnectPending = [bool]$ReconnectWebUi
    $script:uiState = 'start'
    $script:startupFailed  = $false
    $script:startupElapsed = 0
    $script:startupStage   = '正在启动服务进程…'
    $script:labStatus.Text = '正在启动'
    $script:labDetail.Text = '正在准备启动…'
    $script:webUrl = $null
    $script:startupStartedAt = Get-Date
    $script:startupElapsed   = 0
    $script:webUiPhase        = 'waiting'
    $script:webUiPhaseStarted = $null
    $script:webUiLaunchDone   = $false
    Update-Ui
    [System.Windows.Forms.Application]::DoEvents()
    if (-not (Start-HarnessService)) {
        # 进程都没能拉起（缺 Node / 缺 service.cmd / Start 异常）：同步收尾为停止态
        $script:uiState = 'stop'
        $script:webUiPhase = 'idle'
        $script:webUiPhaseStarted = $null
        $script:webUiReconnectPending = $false
        Start-DiskUsageScan
        Update-Ui
    }
}

function Restart-Harness {
    <# 服务运行中时点「重启 DSH」：停服务但保留 Web UI 应用窗口，再异步起。
       Web UI 页面凭持久 Cookie 自动重连；若窗口已不存在，启动完成后再用新令牌打开。#>
    if ($script:exiting) { return }
    $sessions = Get-RunningDshSessions
    if (-not (Confirm-RunningSessions -Action '重启 DSH' -Sessions $sessions)) { return }
    $script:labStatus.Text = '正在重启'
    $script:labDetail.Text = ''
    $script:labDetail.Visible = $false
    [System.Windows.Forms.Application]::DoEvents()
    Stop-HarnessService
    # 不关闭 Web UI 窗口：重启期间页面保持打开，服务恢复后自动重连
    Invoke-StartHarness -ReconnectWebUi
}

# ----------------------------------------------------- Web UI 浏览器选择 --
#
# 默认 Edge；用户可在浏览器块切到 Chrome。选择写入 data\panel-settings.json，
# 面板下次启动时先读取，未手动切换就保持不变。
function Get-WebBrowserInfo {
    <# 返回指定浏览器的可执行文件、进程名与专用配置目录。
       选中的浏览器未安装时 Exe 为空，由调用方回退。 #>
    param([ValidateSet('edge', 'chrome')][string]$Kind = $script:WebBrowser)
    if ($Kind -eq 'chrome') {
        $exe = @(
            "$env:ProgramFiles\Google\Chrome\Application\chrome.exe",
            "${env:ProgramFiles(x86)}\Google\Chrome\Application\chrome.exe",
            "$env:LOCALAPPDATA\Google\Chrome\Application\chrome.exe"
        ) | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
        return [PSCustomObject]@{
            Kind        = 'chrome'
            Name        = 'Chrome'
            ProcessName = 'chrome'
            Exe         = $exe
            ProfileDir  = (Join-Path $script:Root 'chrome-app-profile')
        }
    }
    $exe = @(
        "$env:ProgramFiles\Microsoft\Edge\Application\msedge.exe",
        "${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe",
        "$env:LOCALAPPDATA\Microsoft\Edge\Application\msedge.exe"
    ) | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
    return [PSCustomObject]@{
        Kind        = 'edge'
        Name        = 'Edge'
        ProcessName = 'msedge'
        Exe         = $exe
        ProfileDir  = $script:AppProfileDir
    }
}

function Load-PanelSettings {
    if (-not (Test-Path -LiteralPath $script:SettingsFile)) { return }
    try {
        $o = Get-Content -LiteralPath $script:SettingsFile -Raw -Encoding UTF8 | ConvertFrom-Json
        $v = ([string]$o.webBrowser).ToLowerInvariant()
        if ($v -eq 'edge' -or $v -eq 'chrome') { $script:WebBrowser = $v }
        Write-Log ('已载入面板设置：Web UI 浏览器=' + (Get-WebBrowserInfo).Name)
    } catch {
        Write-Log ('读取面板设置失败，沿用 Edge：' + $_.Exception.Message)
    }
}

function Save-PanelSettings {
    try {
        $dir = Split-Path -Parent $script:SettingsFile
        if (-not (Test-Path -LiteralPath $dir)) {
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
        }
        # 不带 BOM 的 UTF-8，便于其它工具直接读取
        $json = [ordered]@{ webBrowser = $script:WebBrowser } | ConvertTo-Json
        [System.IO.File]::WriteAllText($script:SettingsFile, $json, (New-Object System.Text.UTF8Encoding($false)))
    } catch {
        Write-Log ('保存面板设置失败：' + $_.Exception.Message)
    }
}

function Set-WebBrowser {
    param([ValidateSet('edge', 'chrome')][string]$Kind)
    if ($script:WebBrowser -eq $Kind) { return }
    $script:WebBrowser = $Kind
    Save-PanelSettings
    Update-BrowserUi
    Write-Log ('Web UI 浏览器已切换为 ' + (Get-WebBrowserInfo).Name + '，下次打开页面时生效')
}

function Clear-WebUiProfileHolders {
    <#
      结束仍占用 Web UI 专用配置目录的残留浏览器进程。

      === 为什么必须有这一步（2026-09-24 实测，关键）===
      Web UI 用 `--app=<url> --user-data-dir=<专用目录>` 开成独立窗口。
      实测：若该专用目录**已被残留进程占用**（窗口被硬杀、或上次未干净退出），
      再启动时浏览器的单例机制不会新建独立窗口 —— **60 秒都开不出来**；
      而先清掉占用进程后，**1 秒**就能开出。

      === 安全性 ===
      只结束命令行里**含本专用目录路径**的目标浏览器进程，
      因此**绝不会**影响用户日常浏览用的同一个浏览器（那是另一个 user-data-dir）。
      专用目录里只有 Web UI 页面，没有用户的书签/登录态，无需保留会话。
    #>
    param([Parameter(Mandatory = $true)]$Info)
    $prof = $Info.ProfileDir
    $killed = 0
    try {
        $holders = @(Get-CimInstance Win32_Process -Filter ("Name='" + $Info.ProcessName + ".exe'") -ErrorAction SilentlyContinue |
            Where-Object { $_.CommandLine -and $_.CommandLine -like "*$prof*" })
        foreach ($h in $holders) {
            # 只按 PID 结束（含子进程），绝不用 /IM 镜像名误杀用户其它窗口
            $prev = $ErrorActionPreference
            $ErrorActionPreference = 'SilentlyContinue'
            try { & taskkill.exe /PID $h.ProcessId /T /F *> $null } catch { }
            $ErrorActionPreference = $prev
            $killed++
        }
        if ($killed -gt 0) {
            Start-Sleep -Milliseconds 800   # 等文件锁释放
            Write-Log ('已清理占用 Web UI 专用配置目录的残留 ' + $Info.Name + ' 进程 ' + $killed + ' 个')
        }
    } catch {
        Write-Log ('清理专用配置目录占用进程失败: ' + $_.Exception.Message)
    }
    return $killed
}

function Start-WebUiBrowser {
    <# 用所选浏览器（Edge / Chrome）的应用模式打开 Web UI，得到可被
       Close-WebUiBrowser 可靠关闭的独立窗口。
       返回 $true 表示已用应用模式打开；$false 表示交给了系统默认浏览器。 #>
    param([Parameter(Mandatory = $true)][string]$Url)
    $info = Get-WebBrowserInfo
    if (-not $info.Exe) {
        # 选中的浏览器未安装：回退 Edge；Edge 也没有才交给系统默认浏览器
        $edge = Get-WebBrowserInfo -Kind 'edge'
        if ($edge.Exe) {
            Write-Log ('未找到 ' + $info.Name + '，回退 Edge 应用模式打开 Web UI')
            $info = $edge
        } else {
            Write-Log '未找到 Edge / Chrome，改用系统默认浏览器打开 Web UI（该窗口无法自动关闭）'
            Start-Process $Url
            return $false
        }
    }
    # 先清掉占用该浏览器专用配置目录的残留进程，否则单例机制会吞掉 --app
    $null = Clear-WebUiProfileHolders -Info $info
    Start-Process -FilePath $info.Exe -ArgumentList @(
        "--app=$Url",
        "--user-data-dir=$($info.ProfileDir)",
        '--no-first-run',
        '--no-default-browser-check'
    )
    $script:webUiLaunchDone = $true
    Write-Log ('已用 ' + $info.Name + ' 应用模式打开 Web UI（独立窗口）')
    return $true
}

function Focus-WebUiWindow {
    <# 把已打开的 Web UI 独立应用窗口（标题以 'DeepSeek Harness' 结尾）唤到前台。
       返回 $true 表示找到了窗口并已尝试聚焦。
       枚举必须用 Get-Process（见 P23，FindWindowEx 在本环境恒为空）。 #>
    try {
        if (-not ('DshFocus.Win32' -as [type])) {
            Add-Type -Namespace DshFocus -Name Win32 -MemberDefinition @'
[DllImport("user32.dll")] public static extern bool IsIconic(IntPtr h);
[DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int cmd);
[DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
'@
        }
        $bn = @('msedge', 'chrome', 'firefox', 'brave', 'opera', 'vivaldi', '360se', '360Chrome')
        # 只认标题以 DeepSeek Harness 结尾的独占应用窗口，避免动到用户普通窗口。
        # 若同时开着 Edge/Chrome 两个应用窗口，优先聚焦当前所选浏览器。
        $all = @(Get-Process -ErrorAction SilentlyContinue | Where-Object {
                $bn -contains $_.ProcessName -and $_.MainWindowTitle -match $script:WebUiTitlePattern -and
                $_.MainWindowHandle -ne [IntPtr]::Zero
            })
        if ($all.Count -eq 0) { return $false }
        $sel = (Get-WebBrowserInfo).ProcessName
        $w = $all | Where-Object { $_.ProcessName -eq $sel } | Select-Object -First 1
        if (-not $w) { $w = $all | Select-Object -First 1 }
        if ([DshFocus.Win32]::IsIconic($w.MainWindowHandle)) {
            [void][DshFocus.Win32]::ShowWindow($w.MainWindowHandle, 9)   # SW_RESTORE
        }
        [void][DshFocus.Win32]::SetForegroundWindow($w.MainWindowHandle)
        Write-Log 'Web UI 应用窗口已存在，已将其唤到前台'
        return $true
    } catch {
        Write-Log ('聚焦 Web UI 窗口失败: ' + $_.Exception.Message)
        return $false
    }
}

function Open-WebUi {
    # 「打开 Web UI」按钮（2026-09-24 第 2 版）：
    #   1) 若 Web UI 应用窗口已开着 → 唤到前台（不重复开）
    #   2) 否则用与自动打开**完全相同**的途径（所选浏览器的应用模式 + 独立配置目录）打开
    #   3) 地址**每次从日志重新读**，而不是优先用缓存 $script:webUrl
    #      —— 服务重启后 token 会变，用缓存会打开一个失效页面（401）。
    # 正在自动打开时不要重复触发；等窗口出现或 30 秒超时后再允许手动
    if ($script:webUiPhase -eq 'waiting' -or $script:webUiPhase -eq 'opening') { return }
    if (Focus-WebUiWindow) {
        $script:webUiPhase        = 'idle'
        $script:webUiPhaseStarted = $null
        $script:webUiLaunchDone   = $false
        return
    }

    $url = Get-UrlFromLog
    if ($url) { $script:webUrl = $url }

    if ($url) {
        $script:startupStartedAt = Get-Date
        $script:startupElapsed   = 0
        $script:webUiPhase        = 'opening'
        $script:webUiPhaseStarted = Get-Date
        $script:webUiLaunchDone   = $false
        try {
            if (-not (Start-WebUiBrowser -Url $url)) {
                $script:webUiPhase        = 'ready'
                $script:webUiPhaseStarted = $null
            }
            return
        } catch {
            $script:webUiPhase        = 'ready'
            $script:webUiPhaseStarted = $null
            [System.Windows.Forms.MessageBox]::Show("无法打开浏览器：`n$($_.Exception.Message)",
                $script:WinTitle, 'OK', 'Warning') | Out-Null
            return
        }
    }

    if ((Get-ServicePid) -eq 0) {
        [System.Windows.Forms.MessageBox]::Show("服务尚未启动。`n请先点击主操作条「启动服务」。",
            $script:WinTitle, 'OK', 'Information') | Out-Null
        return
    }

    # 服务在跑但读不到本次 token（非本面板启动），询问是否由面板接管重启
    $r = [System.Windows.Forms.MessageBox]::Show(
        "服务正在运行，但它不是由本面板启动的，因此读不到本次的访问令牌。`n`n" +
        "是否停止当前服务，改由面板重新启动？重启后就能直接打开 Web UI。`n" +
        "（会话记录与密钥都保存在 DSH_HOME，重启不会丢失）",
        $script:WinTitle, 'YesNo', 'Question', 'Button2')
    if ($r -ne 'Yes') { return }

    Stop-HarnessService
    # 接管重启复用统一的异步启动流程：拉起 → 后台轮询端口/令牌 → 用新令牌重开 Web UI
    Invoke-StartHarness
}

function Open-TopUpPage {
    # 充值网页：优先用 Edge 打开 DeepSeek 官方充值页；找不到 Edge 则回退默认浏览器
    $edge = @(
        "$env:ProgramFiles\Microsoft\Edge\Application\msedge.exe",
        "${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe",
        "$env:LOCALAPPDATA\Microsoft\Edge\Application\msedge.exe"
    ) | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1

    try {
        if ($edge) { Start-Process -FilePath $edge -ArgumentList $script:TopUpUrl }
        else       { Start-Process $script:TopUpUrl }
    } catch {
        [System.Windows.Forms.MessageBox]::Show("无法打开浏览器：`n$($_.Exception.Message)",
            $script:WinTitle, 'OK', 'Warning') | Out-Null
    }
}

# ---------------------------------------------------- 运行中会话检测 --
# 只读调用本机 DSH Web 服务的 session/list RPC：
#   1) GET 带访问令牌的地址，换到本次会话的认证 cookie；
#   2) POST /api/session/list，body 为 gateway 的 client-request 信封。
# 返回的 items[].running = $true 即该会话正在运行（含子代理会话、等待输入的会话）。
# 端口未监听视为没有运行中的会话；接口不可用则 Known=$false，由确认弹窗按“无法确认”处理。
function Get-RunningDshSessions {
    $info = [PSCustomObject]@{ Known = $false; Count = 0; Error = '' }
    if (-not (Test-HarnessListening)) {
        $info.Known = $true
        return $info
    }
    $api = 'http://127.0.0.1:' + $script:Port + '/api/session/list'
    $rpcId = [guid]::NewGuid().ToString('N')
    $body = @{
        type    = 'client-request'
        rpcId   = $rpcId
        method  = 'session/list'
        payload = @{ args = @{ _request = @{} } }
    } | ConvertTo-Json -Depth 8 -Compress
    $cache = [System.AppDomain]::CurrentDomain
    $sessKey = 'DshPanelRunningSessionWebSession'
    $resp = $null
    $lastErr = ''
    try {
        # 1) 优先复用会话数轮询已经认证好的 Web 会话（cookie 由持久签名密钥签发，
        #    DSH 重启后仍有效），既不依赖日志里的启动令牌，也不再每次点击都新增设备凭据。
        $webSess = $null
        try { $webSess = $cache.GetData($sessKey) } catch { $webSess = $null }
        if ($webSess) {
            try {
                $resp = Invoke-RestMethod -Uri $api -Method Post -ContentType 'application/json' -Body $body `
                            -WebSession $webSess -TimeoutSec 15 -ErrorAction Stop
            } catch {
                $lastErr = $_.Exception.Message
                $resp = $null
                try { $cache.SetData($sessKey, $null) } catch { }
            }
        }
        # 2) 缓存缺失/失效：按候选地址逐个尝试本次启动令牌（最新日志在前）。
        #    外部方式重启 DSH 时 panel-service.log 是旧令牌，新令牌在 restart 日志里。
        if (-not $resp) {
            $urls = @(Get-WebUiUrlCandidates)
            if ($urls.Count -eq 0) {
                $info.Error = $(if ($lastErr) { $lastErr } else { '未找到访问令牌' })
                return $info
            }
            foreach ($url in $urls) {
                $fresh = $null
                try {
                    $null = Invoke-WebRequest -Uri $url -SessionVariable fresh -UseBasicParsing -TimeoutSec 10 -ErrorAction Stop
                    $resp = Invoke-RestMethod -Uri $api -Method Post -ContentType 'application/json' -Body $body `
                                -WebSession $fresh -TimeoutSec 15 -ErrorAction Stop
                    try { $cache.SetData($sessKey, $fresh) } catch { }
                    break
                } catch {
                    $lastErr = $_.Exception.Message
                    $resp = $null
                }
            }
        }
        if (-not $resp) {
            $info.Error = $(if ($lastErr) { $lastErr } else { '未找到访问令牌' })
            return $info
        }
        if ($resp.type -ne 'server-response' -or $resp.rpcId -ne $rpcId -or -not $resp.result -or -not $resp.result.ok) {
            $info.Error = 'session/list 响应异常'
            return $info
        }
        $items = @($resp.result.value.items)
        $running = @($items | Where-Object { $_.running -eq $true })
        $info.Known = $true
        $info.Count = $running.Count
    } catch {
        $info.Error = $_.Exception.Message
    }
    return $info
}

# 左上角会话数轮询：在后台 runspace 里读取 session/list，主线程只回收整数结果。
# 每 3 秒发起一次；250ms 的结果检查定时器只做 IsCompleted 判断，不阻塞 UI。
function Start-RunningSessionPoll {
    if ($script:sessAsync) { return }
    if ($script:uiState -ne 'run') { return }
    $url = Get-UrlFromLog
    if (-not $url) { $url = $script:webUrl }
    if (-not $url) { return }
    $base = 'http://127.0.0.1:' + $script:Port + '/api/session/list'
$code = @'
$ErrorActionPreference = 'Stop'
try {
    $cache = [System.AppDomain]::CurrentDomain
    $sessKey = 'DshPanelRunningSessionWebSession'
    $webSess = $cache.GetData($sessKey)
    $rpcId = [guid]::NewGuid().ToString('N')
    $body = @{
        type = 'client-request'; rpcId = $rpcId; method = 'session/list'
        payload = @{ args = @{ _request = @{} } }
    } | ConvertTo-Json -Depth 8 -Compress
    $resp = $null
    for ($attempt = 0; $attempt -lt 2; $attempt++) {
        try {
            if ($null -eq $webSess) {
                $webSess = $null
                $null = Invoke-WebRequest -Uri '__URL__' -SessionVariable webSess -UseBasicParsing -TimeoutSec 10
                $cache.SetData($sessKey, $webSess)
            }
            $resp = Invoke-RestMethod -Uri '__BASE__' -Method Post -ContentType 'application/json' -Body $body -WebSession $webSess -TimeoutSec 15
            break
        } catch {
            $cache.SetData($sessKey, $null)
            $webSess = $null
            if ($attempt -eq 1) { throw }
        }
    }
    if ($resp.type -ne 'server-response' -or $resp.rpcId -ne $rpcId -or -not $resp.result -or -not $resp.result.ok) { 'ERR::bad response' }
    else { [int]@($resp.result.value.items | Where-Object { $_.running -eq $true }).Count }
} catch {
    'ERR::' + $_.Exception.Message
}
'@
    $code = $code.Replace('__URL__', $url.Replace("'", "''")).Replace('__BASE__', $base.Replace("'", "''"))
    $rs = $null; $ps = $null
    try {
        $rs = [runspacefactory]::CreateRunspace()
        $rs.ApartmentState = 'MTA'
        $rs.Open()
        $ps = [powershell]::Create()
        $ps.Runspace = $rs
        [void]$ps.AddScript($code)
        $script:sessRs       = $rs
        $script:sessPs       = $ps
        $script:sessAsync    = $ps.BeginInvoke()
        $script:sessAsyncGen = $script:sessPollGen
    } catch {
        $script:sessAsync = $null
        try { if ($ps) { $ps.Dispose() } } catch { }
        try { if ($rs) { $rs.Close(); $rs.Dispose() } } catch { }
        $msg = $_.Exception.Message
        if ($script:sessPollError -ne $msg) {
            Write-Log ('会话数轮询启动失败: ' + $msg)
            $script:sessPollError = $msg
        }
    }
}

function Receive-RunningSessionPoll {
    if (-not $script:sessAsync) { return }
    if (-not $script:sessAsync.IsCompleted) { return }
    $out = $null
    try { $out = $script:sessPs.EndInvoke($script:sessAsync) } catch { $out = 'ERR::' + $_.Exception.Message }
    try { $script:sessPs.Dispose() } catch { }
    try { $script:sessRs.Close(); $script:sessRs.Dispose() } catch { }
    $gen = $script:sessAsyncGen
    $script:sessPs    = $null
    $script:sessRs    = $null
    $script:sessAsync = $null
    if ($gen -ne $script:sessPollGen) { return }
    $text = [string]($out | Select-Object -First 1)
    if (-not $text -or $text -like 'ERR::*') {
        $msg = $(if ($text) { $text.Substring(5) } else { '无响应' })
        if ($script:sessPollError -ne $msg) {
            Write-Log ('会话数轮询失败: ' + $msg)
            $script:sessPollError = $msg
        }
        return
    }
    $n = 0
    if ([int]::TryParse($text, [ref]$n)) {
        if ($n -lt 0) { $n = 0 }
        $script:sessPollError = ''
        if ($n -ne $script:runningSessionCount) {
            $script:runningSessionCount = $n
            try { Update-Ui } catch { }
        }
    }
}

function Update-RunningSessionPoll {
    Receive-RunningSessionPoll
    if ($script:sessAsync) { return }
    if ($script:uiState -ne 'run') { return }
    $now = [Environment]::TickCount
    if ($script:sessLastPollTick -ne 0 -and ($now - $script:sessLastPollTick) -lt $script:sessPollIntervalMs) { return }
    $script:sessLastPollTick = $now
    if (-not (Test-HarnessListening)) { return }
    Start-RunningSessionPoll
}

# 运行中会话保险：检测到有会话正在运行（或无法确认状态）时弹出警告，
# 默认焦点与默认按钮都在「取消」，必须明确点击「确认继续」才放行。
# 没有运行中的会话时直接返回 $true，不打扰用户。
function Confirm-RunningSessions {
    param([string]$Action, [object]$Sessions)
    if ($Sessions.Known -and $Sessions.Count -le 0) { return $true }
    if (-not $Sessions.Known) {
        Write-Log ('会话状态检测失败（' + $Action + '）: ' + $Sessions.Error)
    } else {
        Write-Log ('检测到 ' + $Sessions.Count + ' 个会话正在运行，等待用户确认：' + $Action)
    }

    $dlg = New-Object System.Windows.Forms.Form
    $dlg.AutoScaleMode    = [System.Windows.Forms.AutoScaleMode]::None
    $dlg.Text             = $script:WinTitle
    $dlg.FormBorderStyle  = 'FixedDialog'
    $dlg.MaximizeBox      = $false
    $dlg.MinimizeBox      = $false
    $dlg.ShowInTaskbar    = $false
    $dlg.StartPosition    = 'CenterParent'
    $dlg.ClientSize       = New-Object System.Drawing.Size((S 420), (S 160))
    $dlg.BackColor        = $C.Paper
    $dlg.Font             = New-Font 11
    $dlg.TopMost          = $true
    if (Test-Path -LiteralPath $script:IcoFile) {
        try { $dlg.Icon = New-Object System.Drawing.Icon($script:IcoFile) } catch { }
    }

    if ($Sessions.Known) {
        $titleText  = '检测到 ' + $Sessions.Count + ' 个会话正在运行'
        $titleColor = $C.Danger
        $msgText    = '「' + $Action + '」会立即中断正在运行的会话，未完成的工作可能丢失。确定要继续吗？'
    } else {
        $titleText  = '无法确认会话状态'
        $titleColor = $C.Amber
        $msgText    = '暂时无法查询正在运行的会话，继续操作可能中断正在进行的工作。确定要继续吗？'
    }

    $lblTitle = New-Object System.Windows.Forms.Label
    $lblTitle.Text      = $titleText
    $lblTitle.Font      = New-Font 14 ([System.Drawing.FontStyle]::Bold)
    $lblTitle.ForeColor = $titleColor
    $lblTitle.BackColor = $C.Paper
    $lblTitle.Location  = New-Object System.Drawing.Point((S 24), (S 18))
    $lblTitle.Size      = New-Object System.Drawing.Size((S 372), (S 30))
    $dlg.Controls.Add($lblTitle)

    $lblMsg = New-Object System.Windows.Forms.Label
    $lblMsg.Text      = $msgText
    $lblMsg.Font      = New-Font 10.5
    $lblMsg.ForeColor = $C.TextMain
    $lblMsg.BackColor = $C.Paper
    $lblMsg.TextAlign = [System.Drawing.ContentAlignment]::TopLeft
    $lblMsg.Location  = New-Object System.Drawing.Point((S 24), (S 54))
    $lblMsg.Size      = New-Object System.Drawing.Size((S 372), (S 44))
    $dlg.Controls.Add($lblMsg)

    $btnNo = New-Object System.Windows.Forms.Button
    $btnNo.Text      = '取消'
    $btnNo.Font      = New-Font 11 ([System.Drawing.FontStyle]::Bold)
    $btnNo.Location  = New-Object System.Drawing.Point((S 196), (S 108))
    $btnNo.Size      = New-Object System.Drawing.Size((S 98), (S 36))
    $btnNo.FlatStyle = 'Flat'
    $btnNo.FlatAppearance.BorderColor = $C.Line
    $btnNo.BackColor = $C.White
    $btnNo.ForeColor = $C.TextMain
    $btnNo.DialogResult = [System.Windows.Forms.DialogResult]::No
    $dlg.Controls.Add($btnNo)

    $btnYes = New-Object System.Windows.Forms.Button
    $btnYes.Text      = '确认继续'
    $btnYes.Font      = New-Font 11 ([System.Drawing.FontStyle]::Bold)
    $btnYes.Location  = New-Object System.Drawing.Point((S 300), (S 108))
    $btnYes.Size      = New-Object System.Drawing.Size((S 98), (S 36))
    $btnYes.FlatStyle = 'Flat'
    $btnYes.FlatAppearance.BorderSize = 0
    $btnYes.BackColor = $C.Danger
    $btnYes.ForeColor = $C.White
    $btnYes.DialogResult = [System.Windows.Forms.DialogResult]::Yes
    $dlg.Controls.Add($btnYes)

    $dlg.CancelButton = $btnNo
    $dlg.AcceptButton = $btnNo
    $dlg.Add_Shown({ $btnNo.Focus() }.GetNewClosure())

    $ok = $false
    if ($script:form -and $script:form.IsHandleCreated) {
        $dr = $dlg.ShowDialog($script:form)
    } else {
        $dr = $dlg.ShowDialog()
    }
    if ($dr -eq [System.Windows.Forms.DialogResult]::Yes) { $ok = $true }
    $dlg.Dispose()
    if (-not $ok) { Write-Log ('用户取消操作（存在运行中会话）：' + $Action) }
    return $ok
}

# 二次确认对话框：默认焦点与默认按钮都在「取消」，回车与 Esc 都等于取消
function Confirm-StopService {
    param([switch]$KeepPanel)
    $dlg = New-Object System.Windows.Forms.Form
    $dlg.AutoScaleMode    = [System.Windows.Forms.AutoScaleMode]::None
    $dlg.Text            = $script:WinTitle
    $dlg.FormBorderStyle = 'FixedDialog'
    $dlg.MaximizeBox     = $false
    $dlg.MinimizeBox     = $false
    $dlg.ShowInTaskbar   = $false
    $dlg.StartPosition   = 'CenterParent'
    $dlg.ClientSize      = New-Object System.Drawing.Size((S 420), (S 116))
    $dlg.BackColor       = $C.Paper
    $dlg.Font            = New-Font 11
    $dlg.TopMost         = $true
    if (Test-Path -LiteralPath $script:IcoFile) {
        try { $dlg.Icon = New-Object System.Drawing.Icon($script:IcoFile) } catch { }
    }

    # 按当前状态决定文案：KeepPanel 只停服务，不关闭面板。
    # 确认框只保留标题 + 按钮，不再堆解释性段落。
    switch ($script:uiState) {
        'run' {
            if ($KeepPanel) {
                $dlgTitle = '确认结束 DSH 服务？'
                $yesText  = '结束服务'
            } else {
                $dlgTitle = '确认结束 DSH 服务并关闭面板？'
                $yesText  = '结束并关闭'
            }
            $yesColor = $C.Danger
        }
        'start' {
            $dlgTitle = $(if ($KeepPanel) { '取消启动？' } else { '取消启动并关闭面板？' })
            $yesText  = '取消启动'
            $yesColor = $C.Danger
        }
        default {
            $dlgTitle = '关闭控制面板？'
            $yesText  = '关闭面板'
            $yesColor = $C.Accent
        }
    }

    $lblTitle = New-Object System.Windows.Forms.Label
    $lblTitle.Text      = $dlgTitle
    $lblTitle.Font      = New-Font 14 ([System.Drawing.FontStyle]::Bold)
    $lblTitle.ForeColor = $C.TextMain
    $lblTitle.Location  = New-Object System.Drawing.Point((S 24), (S 20))
    $lblTitle.Size      = New-Object System.Drawing.Size((S 372), (S 30))
    $dlg.Controls.Add($lblTitle)

    $btnNo = New-Object System.Windows.Forms.Button
    $btnNo.Text      = '取消'
    $btnNo.Font      = New-Font 11 ([System.Drawing.FontStyle]::Bold)
    $btnNo.Location  = New-Object System.Drawing.Point((S 196), (S 64))
    $btnNo.Size      = New-Object System.Drawing.Size((S 98), (S 36))
    $btnNo.FlatStyle = 'Flat'
    $btnNo.FlatAppearance.BorderColor = $C.Line
    $btnNo.BackColor = $C.White
    $btnNo.ForeColor = $C.TextMain
    $btnNo.DialogResult = [System.Windows.Forms.DialogResult]::No
    $dlg.Controls.Add($btnNo)

    $btnYes = New-Object System.Windows.Forms.Button
    $btnYes.Text      = $yesText
    $btnYes.Font      = New-Font 11 ([System.Drawing.FontStyle]::Bold)
    $btnYes.Location  = New-Object System.Drawing.Point((S 300), (S 64))
    $btnYes.Size      = New-Object System.Drawing.Size((S 98), (S 36))
    $btnYes.FlatStyle = 'Flat'
    $btnYes.FlatAppearance.BorderSize = 0
    $btnYes.BackColor = $yesColor
    $btnYes.ForeColor = $C.White
    $btnYes.DialogResult = [System.Windows.Forms.DialogResult]::Yes
    $dlg.Controls.Add($btnYes)

    # 关键：默认按钮设为「取消」，回车不会误结束服务
    $dlg.CancelButton = $btnNo
    $dlg.AcceptButton = $btnNo
    $dlg.Add_Shown({ $btnNo.Focus() }.GetNewClosure())

    $ok = $false
    if ($script:form -and $script:form.IsHandleCreated) {
        $dr = $dlg.ShowDialog($script:form)
    } else {
        $dr = $dlg.ShowDialog()
    }
    if ($dr -eq [System.Windows.Forms.DialogResult]::Yes) { $ok = $true }
    $dlg.Dispose()
    return $ok
}

# 只结束 DSH 服务并关闭 Web UI，面板保留打开（次操作「结束 DSH」）
function Stop-DshOnly {
    if ($script:exiting) { return }
    if ($script:uiState -eq 'stop') { return }
    if (-not (Confirm-StopService -KeepPanel)) { return }
    # 现有确认框通过后再做运行中会话检查；有会话则必须再点一次「确认继续」
    $sessions = Get-RunningDshSessions
    if (-not (Confirm-RunningSessions -Action '结束 DSH' -Sessions $sessions)) { return }
    Write-Log ('用户确认结束 DSH 服务（不关闭面板，状态=' + $script:uiState + '）')
    Stop-HarnessService
    $null = Close-WebUiBrowser
    $script:uiState = 'stop'
    $script:startupFailed = $false
    $script:startupStage = ''
    Update-Ui
}

# 结束服务并关闭面板（次操作「结束并关闭 / 关闭面板」）
function Exit-WithStop {
    if ($script:exiting) { return }
    if (-not (Confirm-StopService)) { return }     # 取消则什么都不做
    # 现有确认框通过后再做运行中会话检查；有会话则必须再点一次「确认继续」
    $sessions = Get-RunningDshSessions
    if (-not (Confirm-RunningSessions -Action '结束 DSH 并关闭面板' -Sessions $sessions)) { return }
    $script:exiting = $true
    Write-Log ('用户确认关闭面板（状态=' + $script:uiState + '）')
    Stop-HarnessService
    # 同时关闭承载 Web UI 的浏览器页面（多标签窗口会跳过，见该函数内注释）
    $null = Close-WebUiBrowser
    try { $script:form.Close() } catch { }
}

# 只重启面板自身：不停止 DSH、不碰 Web UI。先起一个隐藏助手进程，由它等本进程
# 完全退出（单实例互斥体释放）后再经 panel-launcher.vbs 拉起新面板。
function Restart-Panel {
    if ($script:exiting) { return }
    $launcher = Join-Path $script:Root 'panel-launcher.vbs'
    if (-not (Test-Path -LiteralPath $launcher)) {
        Write-Log '重启面板失败：找不到 panel-launcher.vbs'
        [System.Windows.Forms.MessageBox]::Show("无法重启面板：`n未找到启动器 $launcher",
            $script:WinTitle, 'OK', 'Warning') | Out-Null
        return
    }
    try {
        $scriptText = @"
`$ErrorActionPreference = 'SilentlyContinue'
Wait-Process -Id $PID -Timeout 30
Start-Sleep -Milliseconds 350
Start-Process -FilePath 'wscript.exe' -ArgumentList '"$launcher"' -WindowStyle Hidden
"@
        $encoded = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($scriptText))
        Start-Process -FilePath 'powershell.exe' -WindowStyle Hidden `
            -ArgumentList @('-NoProfile', '-WindowStyle', 'Hidden', '-EncodedCommand', $encoded) | Out-Null
        Write-Log '用户请求重启面板（不重启 DSH）'
    } catch {
        Write-Log ('重启面板失败: ' + $_.Exception.Message)
        [System.Windows.Forms.MessageBox]::Show("无法重启面板：`n$($_.Exception.Message)",
            $script:WinTitle, 'OK', 'Warning') | Out-Null
        return
    }
    $script:exiting = $true                        # FormClosing 直接放行，不走进停止服务流程
    try { $script:form.Close() } catch { }
}

# ============================================================== 余额查询 ==

function Set-BalanceError {
    <# 余额刷新失败：已有成功值时保留旧值，不把界面打回“获取失败”。
       首次加载就失败才显示错误。 #>
    param([string]$Message)
    $script:balMsg = $Message
    $script:balRefreshing = $false
    Write-Log ('余额刷新失败: ' + $Message)
    if ($null -eq $script:balTotal) { $script:balanceState = 'error' }
}

function Start-BalanceQuery {
    if ($script:balAsync) { return }
    if (-not (Test-Path -LiteralPath $script:CredFile)) {
        $script:balanceState = 'nokey'
        $script:balRefreshing = $false
        return
    }
    # 刷新期间保持当前显示，不切到 loading；新结果到达后由 Update-Ui 直接替换。
    # 这样每 90 秒的自动刷新不会出现“获取中…”的空档。
    $script:balRefreshing = $true

    # 在独立运行空间中异步查询：不额外派生可见进程，也不阻塞界面。
    # 密钥由该运行空间自行读取凭据文件，绝不出现在任何命令行参数中。
    $code = @'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$credPath = '__CREDFILE__'
try {
    if (-not (Test-Path -LiteralPath $credPath)) { 'ERR::未找到凭据文件' }
    $k = $null
    foreach ($ln in (Get-Content -LiteralPath $credPath)) {
        if ($ln -match '^\s*DEEPSEEK_API_KEY\s*:\s*(.+?)\s*$') {
            $k = $Matches[1].Trim().Trim('"').Trim("'"); break
        }
    }
    if (-not $k) { 'ERR::未配置 API Key' }
    $hdr = @{ 'Accept' = 'application/json'; 'Authorization' = "Bearer $k" }
    $r = Invoke-RestMethod -Uri 'https://api.deepseek.com/user/balance' -Headers $hdr -TimeoutSec 20
    ($r | ConvertTo-Json -Compress -Depth 5)
} catch {
    'ERR::' + $_.Exception.Message
}
'@

    # 凭据文件路径随面板根目录走（运行空间里没有外层的变量，只能注入字面量）。
    $code = $code.Replace('__CREDFILE__', $script:CredFile.Replace("'", "''"))

    try {
        $rs = [runspacefactory]::CreateRunspace()
        $rs.ApartmentState = 'MTA'
        $rs.Open()
        $ps = [powershell]::Create()
        $ps.Runspace = $rs
        [void]$ps.AddScript($code)
        $script:balRs    = $rs
        $script:balPs    = $ps
        $script:balAsync = $ps.BeginInvoke()
    } catch {
        Set-BalanceError $_.Exception.Message
        $script:balRefreshing = $false
        $script:balAsync     = $null
    }
}

function Receive-BalanceResult {
    if (-not $script:balAsync) { return }
    if (-not $script:balAsync.IsCompleted) { return }

    $out = $null
    try { $out = $script:balPs.EndInvoke($script:balAsync) } catch { $out = 'ERR::' + $_.Exception.Message }
    try { $script:balPs.Dispose() } catch { }
    try { $script:balRs.Close(); $script:balRs.Dispose() } catch { }
    $script:balPs    = $null
    $script:balRs    = $null
    $script:balAsync = $null
    $script:balRefreshing = $false

    if (-not $out) { Set-BalanceError '无响应'; return }
    $out = ($out | Select-Object -First 1)

    if ($out -like 'ERR::*') {
        Set-BalanceError ([string]$out.Substring(6))
        return
    }
    try {
        $o = [string]$out | ConvertFrom-Json
        $b = $o.balance_infos | Select-Object -First 1
        $script:balanceState = 'ok'
        $script:balMsg       = $null
        $script:balCurrency  = $b.currency
        $script:balTotal     = $b.total_balance
        $script:balGranted   = $b.granted_balance
        $script:balTopped    = $b.topped_up_balance
        $script:balAvailable = $o.is_available
    } catch {
        Set-BalanceError '返回格式无法解析'
    }
}

# ============================================================== 版本检查 ==
#
# 只查 npm registry 的 latest，不下载、不升级；查询放到独立运行空间，
# 避免点击按钮时把 UI 线程按住网络超时。

function Start-VersionCheck {
    if ($script:verAsync) { return }
    $script:verState  = 'checking'
    $script:verLatest = $null

    $code = @'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
try {
    $r = Invoke-RestMethod -Uri 'https://registry.npmjs.org/@deepseek-ai/dsh/latest' -TimeoutSec 20
    $r.version
} catch {
    'ERR::' + $_.Exception.Message
}
'@
    try {
        $rs = [runspacefactory]::CreateRunspace()
        $rs.ApartmentState = 'MTA'
        $rs.Open()
        $ps = [powershell]::Create()
        $ps.Runspace = $rs
        [void]$ps.AddScript($code)
        $script:verRs    = $rs
        $script:verPs    = $ps
        $script:verAsync = $ps.BeginInvoke()
    } catch {
        $script:verState = 'error'
        $script:verAsync = $null
        Write-Log ('版本检查启动失败: ' + $_.Exception.Message)
    }
    Update-Ui
}

function Receive-VersionResult {
    if (-not $script:verAsync) { return }
    if (-not $script:verAsync.IsCompleted) { return }

    $out = $null
    try { $out = $script:verPs.EndInvoke($script:verAsync) } catch { $out = 'ERR::' + $_.Exception.Message }
    try { $script:verPs.Dispose() } catch { }
    try { $script:verRs.Close(); $script:verRs.Dispose() } catch { }
    $script:verPs    = $null
    $script:verRs    = $null
    $script:verAsync = $null

    if (-not $out) {
        $script:verState = 'error'
        Write-Log '版本检查无响应'
        return
    }
    $out = [string]($out | Select-Object -First 1)
    if ($out -like 'ERR::*') {
        $script:verState = 'error'
        Write-Log ('版本检查失败: ' + $out.Substring(5))
        return
    }
    $latest = $out.Trim()
    if (-not $latest) { $script:verState = 'error'; return }
    $script:verLatest = $latest
    if ($script:dshVersion -eq $latest) { $script:verState = 'latest' }
    else { $script:verState = 'outdated' }
    Write-Log ('版本检查: 当前=' + $script:dshVersion + ' 最新=' + $latest)
}

# ---------------------------------------------------- DeepSeek 官方状态 --
# 只用公开的 Flashduty 状态页 JSON 摘要，不调用任何模型。
# status.deepseek.com 的底层是 Flashduty；本机直连自定义域名的 HTTPS 会被重置，
# 所以优先用同一个 page_id 的平台域名，失败时再回退自定义域名。
function Start-DsStatusQuery {
    if ($script:dsAsync) { return }
    # 刷新期间不改 dsStatusState / dsStatusDetail：界面保留上一次的状态词，
    # 不出现「获取中…」之类的加载提示；结果到达后由 Update-Ui 原地替换。
    $code = @'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$urls = @(
    'https://cn.statuspage.flashduty.com/api/status-page/6410630422455/summary/active',
    'https://status.deepseek.com/api/status-page/6410630422455/summary/active'
)
$out = ''
$last = ''
foreach ($u in $urls) {
    try {
        $r = Invoke-RestMethod -Uri $u -TimeoutSec 15 -Headers @{
            Accept = 'application/json'
            'User-Agent' = 'DSH-Launch-Panel'
        }
        $out = $r | ConvertTo-Json -Depth 12 -Compress
        break
    } catch {
        $last = $_.Exception.Message
    }
}
if ($out) { $out } else { 'ERR::' + $last }
'@
    try {
        $rs = [runspacefactory]::CreateRunspace()
        $rs.ApartmentState = 'MTA'
        $rs.Open()
        $ps = [powershell]::Create()
        $ps.Runspace = $rs
        [void]$ps.AddScript($code)
        $script:dsRs    = $rs
        $script:dsPs    = $ps
        $script:dsAsync = $ps.BeginInvoke()
    } catch {
        $script:dsStatusState  = 'error'
        $script:dsStatusDetail = 'DeepSeek 状态获取失败：' + $_.Exception.Message + "`n将在 90 秒后自动重试，也可点击状态词立即重试。"
        $script:dsAsync        = $null
        Write-Log ('DeepSeek 状态查询启动失败: ' + $_.Exception.Message)
    }
    Update-Ui
}

function Receive-DsStatusResult {
    if (-not $script:dsAsync) { return }
    if (-not $script:dsAsync.IsCompleted) { return }

    $out = $null
    try { $out = $script:dsPs.EndInvoke($script:dsAsync) } catch { $out = 'ERR::' + $_.Exception.Message }
    try { $script:dsPs.Dispose() } catch { }
    try { $script:dsRs.Close(); $script:dsRs.Dispose() } catch { }
    $script:dsPs    = $null
    $script:dsRs    = $null
    $script:dsAsync = $null

    $out = [string]($out | Select-Object -First 1)
    if (-not $out -or $out -like 'ERR::*') {
        $msg = $(if ($out) { $out.Substring(5) } else { '无响应' })
        $script:dsStatusState  = 'error'
        $script:dsStatusDetail = 'DeepSeek 状态获取失败：' + $msg + "`n将在 90 秒后自动重试，也可点击状态词立即重试。"
        Write-Log ('DeepSeek 状态获取失败: ' + $msg)
        return
    }

    try {
        $j = $out | ConvertFrom-Json
        $data = $j.data
        $changes = @($data.active_changes)
    } catch {
        $script:dsStatusState  = 'error'
        $script:dsStatusDetail = 'DeepSeek 状态数据解析失败。' + "`n将在 90 秒后自动重试，也可点击状态词立即重试。"
        Write-Log ('DeepSeek 状态数据解析失败: ' + $_.Exception.Message)
        return
    }

    $level = 'ok'
    $titles = @()
    foreach ($ch in $changes) {
        $isMaint = ([string]$ch.type -eq 'maintenance' -or [string]$ch.status -match 'maintenance|scheduled')
        if ($ch.title) { $titles += [string]$ch.title }
        $rank = $(if ($isMaint) { 'maintenance' } else { 'degraded' })
        $comps = @($ch.affected_components)
        foreach ($c in $comps) {
            switch ([string]$c.status) {
                'full_outage'      { $rank = 'outage' }
                'partial_outage'   { $rank = 'outage' }
                'degraded'         { if ($rank -ne 'outage') { $rank = 'degraded' } }
                'under_maintenance' { if ($rank -eq 'ok') { $rank = 'maintenance' } }
            }
        }
        if ($comps.Count -eq 0) {
            if ([string]$ch.type -eq 'maintenance') { $rank = 'maintenance' }
            elseif (([string]$ch.title + ' ' + [string]$ch.status) -match '中断|unavailable|outage|full') { $rank = 'outage' }
            else { $rank = 'degraded' }
        }
        if ($rank -eq 'outage') { $level = 'outage' }
        elseif ($rank -eq 'degraded' -and $level -ne 'outage') { $level = 'degraded' }
        elseif ($rank -eq 'maintenance' -and $level -eq 'ok') { $level = 'maintenance' }
    }
    if ($changes.Count -gt 0 -and $level -eq 'ok') { $level = 'degraded' }

    $script:dsStatusState = $level
    if ($level -eq 'outage') { $label = '异常' }
    elseif ($level -eq 'degraded') { $label = '性能下降' }
    elseif ($level -eq 'maintenance') { $label = '维护中' }
    else { $label = '正常' }

    if ($titles.Count -gt 0) {
        $detail = '进行中的事件：' + (($titles | Select-Object -First 2) -join '；')
        if ($titles.Count -gt 2) { $detail += (' 等 ' + $titles.Count + ' 项') }
    } else {
        $detail = '当前没有进行中的事件'
    }
    $detail += "`n更新于 " + (Get-Date).ToString('HH:mm:ss') + " · 数据来自 status.deepseek.com 公开 JSON，未调用模型。"
    $script:dsStatusDetail = $detail
    Write-Log ('DeepSeek 官方状态: ' + $label + $(if ($titles.Count -gt 0) { ' / ' + ($titles -join '；') } else { '' }))
}

# ============================================================== 界面构建 ==
#
# 设计语言（2026-12 重做）：
#   · 深墨刊头 —— 运行状态是唯一的大字号主角，不再把所有信息都装进同质卡片
#   · 浅色操作台 —— 发丝线分隔，方角操作条，不用阴影/渐变/大圆角
#   · 单一强调色 —— DSH 品牌蓝 #4D6BFE，只给主操作和关键数字
#   · 次操作与危险操作降低视觉权重：重启 / 结束 / 结束并关闭三键并排
#   · 技能库已移除（页面、按钮、桥接与相关数据全部删除）

# 扁平按钮：方角、单色、悬停只换底色。使用真实 Button 以保留 Tab 焦点与回车触发。
function New-FlatButton {
    param(
        [int]$X, [int]$Y, [int]$W, [int]$H,
        [string]$Text,
        [System.Drawing.Color]$Bg,
        [System.Drawing.Color]$Fg,
        [System.Drawing.Color]$HoverBg,
        [System.Drawing.Color]$Border = [System.Drawing.Color]::Empty,
        [double]$Size = 12,
        [scriptblock]$OnClick
    )
    $b = New-Object System.Windows.Forms.Button
    $b.Location  = New-Object System.Drawing.Point($X, $Y)
    $b.Size      = New-Object System.Drawing.Size($W, $H)
    $b.Text      = $Text
    $b.Font      = New-Font $Size ([System.Drawing.FontStyle]::Bold)
    $b.FlatStyle = 'Flat'
    $b.UseVisualStyleBackColor = $false
    $b.FlatAppearance.BorderSize = 0
    $b.FlatAppearance.MouseOverBackColor = $HoverBg
    $b.FlatAppearance.MouseDownBackColor = $HoverBg
    $b.BackColor = $Bg
    $b.ForeColor = $Fg
    $b.Cursor    = [System.Windows.Forms.Cursors]::Hand
    $b.TabStop   = $true
    if ($Border -ne [System.Drawing.Color]::Empty) {
        $b.FlatAppearance.BorderSize  = 1
        $b.FlatAppearance.BorderColor = $Border
    }
    if ($OnClick) { $b.Add_Click($OnClick) }
    return $b
}

function New-Hairline {
    param([int]$X, [int]$Y, [int]$W)
    $p = New-Object System.Windows.Forms.Panel
    $p.Location  = New-Object System.Drawing.Point($X, $Y)
    $p.Size      = New-Object System.Drawing.Size($W, 1)
    $p.BackColor = $C.Line
    return $p
}

# 浏览器块 Edge / Chrome 二选一的选中态：只改文字颜色，不画框。
function Update-BrowserUi {
    if (-not $script:btnBrowserEdge) { return }
    $edgeOn = ($script:WebBrowser -eq 'edge')
    foreach ($pair in @(
        @{ Btn = $script:btnBrowserEdge; On = $edgeOn },
        @{ Btn = $script:btnBrowserChrome; On = (-not $edgeOn) }
    )) {
        $b = $pair.Btn
        # 纯文字 + 浏览器图标，不再画边框/填充；选中项只改文字颜色。
        $b.BackColor = $C.Paper
        $b.ForeColor = $(if ($pair.On) { $C.Accent } else { $C.TextSub })
        $b.Font      = $script:BrowserFont
        $b.FlatAppearance.MouseOverBackColor = $C.Paper
        $b.FlatAppearance.MouseDownBackColor = $C.Paper
    }
}

# 从浏览器 exe 取图标，按当前字体高度缩放；取不到时给一个同尺寸的圆点兜底。
function Get-BrowserIconBitmap {
    param([string]$Kind, [int]$Size)
    $Size = [Math]::Max(1, $Size)
    $bmp = New-Object System.Drawing.Bitmap($Size, $Size)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
    try {
        $info = Get-WebBrowserInfo $Kind
        if ($info.Exe -and (Test-Path -LiteralPath $info.Exe)) {
            $ico = [System.Drawing.Icon]::ExtractAssociatedIcon($info.Exe)
            if ($ico) {
                $src = $ico.ToBitmap()
                $g.DrawImage($src, (New-Object System.Drawing.Rectangle(0, 0, $Size, $Size)))
                $src.Dispose()
                $ico.Dispose()
                $g.Dispose()
                return $bmp
            }
        }
    } catch { }
    $dot = $(if ($Kind -eq 'chrome') { [System.Drawing.Color]::FromArgb(66, 133, 244) }
             else { [System.Drawing.Color]::FromArgb(0, 120, 212) })
    $brush = New-Object System.Drawing.SolidBrush($dot)
    $g.FillEllipse($brush, 1, 1, ($Size - 2), ($Size - 2))
    $brush.Dispose()
    $g.Dispose()
    return $bmp
}

# Panel 的 DoubleBuffered 是 protected 属性；自绘刊头必须开双缓冲，
# 否则每次重绘都会先刷深色底、再画状态灯，肉眼看到圆点闪一下。
function Enable-DoubleBuffer {
    param([System.Windows.Forms.Control]$Control)
    try {
        $prop = [System.Windows.Forms.Control].GetProperty('DoubleBuffered',
            [System.Reflection.BindingFlags]'Instance,NonPublic')
        if ($prop) { $prop.SetValue($Control, $true) }
    } catch { }
}

# 系统标题栏保持深墨色：产品名只在这里出现，整条标题栏就是可按住拖动的窗口把手。
# Windows 11 的 DWM 属性；旧系统调用失败时静默保留原样。
# 颜色参数是 COLORREF（0x00BBGGRR），不是 .NET 的 ARGB。
function Set-DarkCaption {
    try {
        $dark = 1
        [void][Dsh.Win32]::DwmSetWindowAttribute($script:form.Handle, 20, [ref]$dark, 4)   # 深色标题栏
        $caption = 1775124   # #14161B -> B=0x1B G=0x16 R=0x14
        [void][Dsh.Win32]::DwmSetWindowAttribute($script:form.Handle, 35, [ref]$caption, 4)
        [void][Dsh.Win32]::DwmSetWindowAttribute($script:form.Handle, 34, [ref]$caption, 4)   # 边框同色
        $text = 16777215     # COLORREF 白色
        [void][Dsh.Win32]::DwmSetWindowAttribute($script:form.Handle, 36, [ref]$text, 4)
    } catch { }
}

# ---------------------------------------------------------------- 主窗口 --
$script:form = New-Object System.Windows.Forms.Form
$script:form.AutoScaleMode   = [System.Windows.Forms.AutoScaleMode]::None   # 所有尺寸已由 S() 按 DPI 换算，禁止二次缩放
$script:form.Text            = $script:WinTitle
$script:form.ClientSize      = New-Object System.Drawing.Size((S 546), (S 420))
$script:form.FormBorderStyle = 'FixedSingle'      # 固定尺寸，不可拉伸
$script:form.MaximizeBox     = $false
# MinimizeBox 必须为 $true —— 否则任务栏图标"再点一次"无法最小化窗口。
# 机制（2026-11-09 实测）：ControlBox=$false 会把 WS_MINIMIZEBOX 一并清掉；
#   缺了这个样式，资源管理器不把第二次点击当作"最小化活动窗口"，
#   表现就是"能点开、再点不小"。把它设为 $true 后 WS_MINIMIZEBOX 存在，
#   而 ControlBox 仍为 $false，因此**右上角不会出现最小化/最大化按钮**（无视觉变化）。
# 注意：不要"顺手"把它改回 $false；也不要为了这个去打开 ControlBox（会带回 X 按钮，用户明确不要）。
$script:form.MinimizeBox     = $true
$script:form.ControlBox      = $false             # 彻底去掉右上角 X 与系统菜单
$script:form.ShowInTaskbar   = $true              # 显式声明：任务栏要有图标，且可往返最小化
$script:form.StartPosition   = 'CenterScreen'
$script:form.BackColor       = $C.Paper
$script:form.ForeColor       = $C.TextMain
$script:form.Font            = New-Font 11
if (Test-Path -LiteralPath $script:IcoFile) {
    try { $script:form.Icon = New-Object System.Drawing.Icon($script:IcoFile) } catch { }
}
$script:form.Add_Shown({ Set-DarkCaption })
Enable-DoubleBuffer $script:form

# ---------------------------------------------------------------- 刊头 --
# 白底刊头：左侧是 DSH 运行状态（绿点 + 大字 + PID/时长），
# 右侧是 DeepSeek 服务状态与 DSH 版本两行。分隔竖线 x=194 与下方信息带的
# 第一条分隔线对齐。底部用一条 2px 品牌蓝收边，是整页唯一的粗线。
$script:header = New-Object System.Windows.Forms.Panel
$script:header.Dock      = [System.Windows.Forms.DockStyle]::Top
$script:header.Height    = S 104
$script:header.BackColor = $C.Paper
Enable-DoubleBuffer $script:header
$script:header.Add_Paint({
    param($s, $e)
    $e.Graphics.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    # 刊头下沿的品牌蓝：整套界面唯一的高饱和粗线
    $line = New-Object System.Drawing.SolidBrush($C.Accent)
    $e.Graphics.FillRectangle($line, 0, ($s.Height - (S 2)), $s.Width, (S 2))
    $line.Dispose()
    # 状态灯：运行绿 / 启动灰 / 停止红；服务已监听但 Web UI 未就绪时用蓝/琥珀
    if ($script:uiState -eq 'run' -and $script:webUiPhase -ne 'idle') {
        $dot = $(if ($script:webUiPhase -eq 'ready') { $C.Amber } else { $C.Accent })
    } else {
        $dot = switch ($script:uiState) {
            'run'   { $C.Green }
            'start' { $C.Gray }
            default { $C.Danger }
        }
    }
    $sb = New-Object System.Drawing.SolidBrush($dot)
    $e.Graphics.FillEllipse($sb, (S 18), (S 31), (S 12), (S 12))
    $sb.Dispose()
})
$script:form.Controls.Add($script:header)

$script:labStatus = New-Object System.Windows.Forms.Label
$script:labStatus.Text      = '检测中'
$script:labStatus.Font      = New-Font 20 ([System.Drawing.FontStyle]::Bold)
$script:labStatus.ForeColor = $C.Ink
$script:labStatus.BackColor = $C.Paper
$script:labStatus.TextAlign = [System.Drawing.ContentAlignment]::MiddleLeft
$script:labStatus.Location  = New-Object System.Drawing.Point((S 37), (S 14))
$script:labStatus.Size      = New-Object System.Drawing.Size((S 220), (S 40))
$script:header.Controls.Add($script:labStatus)

$script:labDetail = New-Object System.Windows.Forms.Label
$script:labDetail.Font      = New-Font 9
$script:labDetail.ForeColor = $C.TextSub
$script:labDetail.BackColor = $C.Paper
$script:labDetail.TextAlign = [System.Drawing.ContentAlignment]::MiddleLeft
$script:labDetail.AutoEllipsis = $true
$script:labDetail.Location  = New-Object System.Drawing.Point((S 38), (S 55))
$script:labDetail.Size      = New-Object System.Drawing.Size((S 150), (S 18))
$script:header.Controls.Add($script:labDetail)

# 刊头左区（运行状态）与右区（服务状态 + 版本）之间的发丝竖线
# 继续右移一点点到 x=281，给 20pt 大字“当前无会话运行”留出余量；右栏整体再右移 4（相对旧版共 +83）
$headerRule = New-Object System.Windows.Forms.Panel
$headerRule.Location  = New-Object System.Drawing.Point((S 281), (S 22))
$headerRule.Size      = New-Object System.Drawing.Size(1, (S 74))
$headerRule.BackColor = $C.Line
$script:header.Controls.Add($headerRule)

# ---- 刊头右区：API 服务状态 + DSH 版本（两行同构）----
# 两行共用同一字号/字重：标签灰色，值用语义色或墨色。不设独立按钮：
# 点击状态词（正常/异常等）立即刷新 API 状态；点击版本号立即检查更新。
$script:HeaderRowFont  = New-Font 13.5 ([System.Drawing.FontStyle]::Bold)
$script:HeaderLinkFont = New-Object System.Drawing.Font($script:HeaderRowFont,
    ([System.Drawing.FontStyle]::Bold -bor [System.Drawing.FontStyle]::Underline))

# 第一行：API服务状态正常（前缀灰色，状态词按健康度着色且可点击）
$script:labDsPrefix = New-Object System.Windows.Forms.Label
$script:labDsPrefix.Text      = 'API服务状态'
$script:labDsPrefix.Font      = $script:HeaderRowFont
$script:labDsPrefix.ForeColor = $C.TextMute
$script:labDsPrefix.BackColor = $C.Paper
$script:labDsPrefix.TextAlign = [System.Drawing.ContentAlignment]::MiddleLeft
$script:labDsPrefix.Location  = New-Object System.Drawing.Point((S 294), (S 15))
$script:labDsPrefix.Size      = New-Object System.Drawing.Size((S 120), (S 28))
$script:header.Controls.Add($script:labDsPrefix)

$script:labDsStatus = New-Object System.Windows.Forms.Label
$script:labDsStatus.Text      = '待刷新'
$script:labDsStatus.Font      = $script:HeaderRowFont
$script:labDsStatus.ForeColor = $C.TextMute
$script:labDsStatus.BackColor = $C.Paper
$script:labDsStatus.TextAlign = [System.Drawing.ContentAlignment]::MiddleLeft
$script:labDsStatus.AutoEllipsis = $true
$script:labDsStatus.Location  = New-Object System.Drawing.Point((S 414), (S 15))
$script:labDsStatus.Size      = New-Object System.Drawing.Size((S 120), (S 28))
$script:labDsStatus.Cursor    = [System.Windows.Forms.Cursors]::Hand
$script:labDsStatus.Add_Click({ Start-DsStatusQuery })
$script:labDsStatus.Add_MouseEnter({ param($s, $e) $s.Font = $script:HeaderLinkFont })
$script:labDsStatus.Add_MouseLeave({ param($s, $e) $s.Font = $script:HeaderRowFont })
$script:header.Controls.Add($script:labDsStatus)

# 第二行：DSH版本：0.3.0-rc.4（标签灰色、版本号墨色且可点击），更新结果小字放在版本号下方
$script:labVerLab = New-Object System.Windows.Forms.Label
$script:labVerLab.Text      = 'DSH版本：'
$script:labVerLab.Font      = $script:HeaderRowFont
$script:labVerLab.ForeColor = $C.TextMute
$script:labVerLab.BackColor = $C.Paper
$script:labVerLab.TextAlign = [System.Drawing.ContentAlignment]::MiddleLeft
$script:labVerLab.Location  = New-Object System.Drawing.Point((S 294), (S 51))
$script:labVerLab.Size      = New-Object System.Drawing.Size((S 110), (S 28))
$script:header.Controls.Add($script:labVerLab)

$script:dshVersion = Get-DshVersion

$script:labVersion = New-Object System.Windows.Forms.Label
$script:labVersion.Text      = $script:dshVersion
$script:labVersion.Font      = $script:HeaderRowFont
$script:labVersion.ForeColor = $C.Ink
$script:labVersion.BackColor = $C.Paper
$script:labVersion.TextAlign = [System.Drawing.ContentAlignment]::MiddleLeft
$script:labVersion.AutoEllipsis = $true
$script:labVersion.Location  = New-Object System.Drawing.Point((S 405), (S 51))
$script:labVersion.Size      = New-Object System.Drawing.Size((S 130), (S 28))
$script:labVersion.Cursor    = [System.Windows.Forms.Cursors]::Hand
$script:labVersion.Add_Click({ Start-VersionCheck })
$script:labVersion.Add_MouseEnter({ param($s, $e) $s.Font = $script:HeaderLinkFont; $s.ForeColor = $C.AccentDeep })
$script:labVersion.Add_MouseLeave({ param($s, $e) $s.Font = $script:HeaderRowFont; $s.ForeColor = $C.Ink })
$script:header.Controls.Add($script:labVersion)

$script:labUpdateMsg = New-Object System.Windows.Forms.Label
$script:labUpdateMsg.Font      = New-Font 8.5
$script:labUpdateMsg.ForeColor = $C.TextMute
$script:labUpdateMsg.BackColor = $C.Paper
$script:labUpdateMsg.TextAlign = [System.Drawing.ContentAlignment]::MiddleLeft
$script:labUpdateMsg.Location  = New-Object System.Drawing.Point((S 405), (S 82))
$script:labUpdateMsg.Size      = New-Object System.Drawing.Size((S 127), (S 16))
$script:labUpdateMsg.AutoEllipsis = $true
$script:header.Controls.Add($script:labUpdateMsg)

# ---- 自绘「最小化」按钮（右上角，浮在刊头之上）----
#
# 为什么需要自绘：窗体设了 ControlBox=$false（用户要求去掉右上角 X 与系统菜单），
# 系统标题栏的按钮全部不可用。所以最小化必须自己画一个。
# 行为：点击 → 窗体最小化到**任务栏**（WindowState=Minimized），不是最小化到托盘。
$script:btnMin = New-Object System.Windows.Forms.Panel
$script:btnMin.Size      = New-Object System.Drawing.Size((S 32), (S 24))
$script:btnMin.Location  = New-Object System.Drawing.Point((S 510), (S 20))
$script:btnMin.BackColor = $C.Paper
$script:btnMin.Cursor    = [System.Windows.Forms.Cursors]::Hand
$script:btnMin.Tag       = @{ Hover = 0.0 }
Enable-DoubleBuffer $script:btnMin
$script:btnMin.Add_Paint({
    param($s, $e)
    $e.Graphics.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $t = [double]$s.Tag.Hover
    if ($t -gt 0.01) {
        $bg = [System.Drawing.Color]::FromArgb(
            [int]($C.Paper.R + ($C.HoverMist.R - $C.Paper.R) * $t),
            [int]($C.Paper.G + ($C.HoverMist.G - $C.Paper.G) * $t),
            [int]($C.Paper.B + ($C.HoverMist.B - $C.Paper.B) * $t))
        $br = New-Object System.Drawing.SolidBrush($bg)
        $e.Graphics.FillRectangle($br, 0, 0, $s.Width, $s.Height)
        $br.Dispose()
    }
    $pen = New-Object System.Drawing.Pen($C.TextSub, 1.6)
    $y = [int]($s.Height / 2)
    $e.Graphics.DrawLine($pen, [int]($s.Width * 0.28), $y, [int]($s.Width * 0.72), $y)
    $pen.Dispose()
})
$ht = $script:AnimTargets
$minEnter = { param($s, $e) $ht[$script:btnMin] = 1.0 }.GetNewClosure()
$minLeave = { param($s, $e) $ht[$script:btnMin] = 0.0 }.GetNewClosure()
$minClick = { param($s, $e) $script:form.WindowState = [System.Windows.Forms.FormWindowState]::Minimized }.GetNewClosure()
$script:btnMin.Add_MouseEnter($minEnter)
$script:btnMin.Add_MouseLeave($minLeave)
$script:btnMin.Add_Click($minClick)
$script:AnimTargets[$script:btnMin] = 0.0
$script:form.Controls.Add($script:btnMin)
$script:btnMin.BringToFront()

# ------------------------------------------------------------ 信息带 --
# 一行三块：系统资源 | 浏览器 | 账户余额（DeepSeek 服务状态与 DSH 版本已移入刊头）
# 块之间用 1px 发丝竖线分隔，不用卡片。三列等距网格：18+160 | 211+114 | 358+170。
# ---- 第 1 块：系统资源（纵向三行） ----
$script:labResCap = New-Object System.Windows.Forms.Label
$script:labResCap.Text      = '系统资源'
$script:labResCap.Font      = New-Font 9.5
$script:labResCap.ForeColor = $C.TextMute
$script:labResCap.BackColor = $C.Paper
$script:labResCap.TextAlign = [System.Drawing.ContentAlignment]::MiddleLeft
$script:labResCap.Location  = New-Object System.Drawing.Point((S 18), (S 118))
$script:labResCap.Size      = New-Object System.Drawing.Size((S 160), (S 18))
$script:form.Controls.Add($script:labResCap)

# 资源三行：11.5pt 加粗、标签用更深的石板灰，行高 24，三行正好填满到信息带底边 y=224
$script:ResFont = New-Font 11.5 ([System.Drawing.FontStyle]::Bold)
$script:resLine = New-Object System.Windows.Forms.Panel
$script:resLine.Location  = New-Object System.Drawing.Point((S 18), (S 138))
$script:resLine.Size      = New-Object System.Drawing.Size((S 160), (S 72))
$script:resLine.BackColor = $C.Paper
Enable-DoubleBuffer $script:resLine
$script:resLine.Add_Paint({
    param($s, $e)
    $g = $e.Graphics
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $g.TextRenderingHint = [System.Drawing.Text.TextRenderingHint]::ClearTypeGridFit
    $fmt = New-Object System.Drawing.StringFormat
    $fmt.LineAlignment = [System.Drawing.StringAlignment]::Center
    $fmt.FormatFlags = [System.Drawing.StringFormatFlags]::NoWrap
    $mute = New-Object System.Drawing.SolidBrush($C.TextSub)

    $cpuDshText = if ($null -ne $script:perfCpuDsh) { '{0:0}%' -f $script:perfCpuDsh } else { '—' }
    $cpuTotText = if ($null -ne $script:perfCpuTotal) { '{0:0}%' -f $script:perfCpuTotal } else { '—' }
    $cpuDshColor = if ($null -ne $script:perfCpuDsh) { Get-UsageColor $script:perfCpuDsh } else { $C.TextSub }
    $cpuTotColor = if ($null -ne $script:perfCpuTotal) { Get-UsageColor $script:perfCpuTotal } else { $C.TextSub }

    $memDshText = if ($null -ne $script:perfMemDshPct) { '{0:0}%' -f $script:perfMemDshPct } else { '—' }
    $memTotText = if ($null -ne $script:perfMemTotal) { '{0:0}%' -f $script:perfMemTotal } else { '—' }
    $memDshColor = if ($null -ne $script:perfMemDshPct) { Get-UsageColor $script:perfMemDshPct } else { $C.TextSub }
    $memTotColor = if ($null -ne $script:perfMemTotal) { Get-UsageColor $script:perfMemTotal } else { $C.TextSub }

    $diskDshText = if ($null -ne $script:perfDiskDshPct) { '{0:0.00}%' -f $script:perfDiskDshPct } else { '—' }
    $diskTotText = if ($null -ne $script:perfDiskTotal) { '{0:0}%' -f $script:perfDiskTotal } else { '—' }
    $diskDshColor = if ($null -ne $script:perfDiskDshPct) { Get-UsageColor $script:perfDiskDshPct } else { $C.TextSub }
    $diskTotColor = if ($null -ne $script:perfDiskTotal) { Get-UsageColor $script:perfDiskTotal } else { $C.TextSub }

    $items = @(
        @{ Label='CPU';  Dsh=$cpuDshText;  DshColor=$cpuDshColor;  Tot=$cpuTotText;  TotColor=$cpuTotColor },
        @{ Label='内存'; Dsh=$memDshText;  DshColor=$memDshColor;  Tot=$memTotText;  TotColor=$memTotColor },
        @{ Label='磁盘'; Dsh=$diskDshText; DshColor=$diskDshColor; Tot=$diskTotText; TotColor=$diskTotColor }
    )
    $rowH = [float](S 24)
    $labelW = [float](S 46)
    $gap  = [float](S 4)
    for ($i = 0; $i -lt $items.Count; $i++) {
        $it = $items[$i]
        $y = [float](S (24 * $i))
        $g.DrawString($it.Label, $script:ResFont, $mute,
            [System.Drawing.RectangleF]::new(0, $y, $labelW, $rowH), $fmt)
        $cursor = $labelW
        $dshBrush = New-Object System.Drawing.SolidBrush($it.DshColor)
        $sz = $g.MeasureString($it.Dsh, $script:ResFont)
        $g.DrawString($it.Dsh, $script:ResFont, $dshBrush,
            [System.Drawing.RectangleF]::new($cursor, $y, $sz.Width + $gap, $rowH), $fmt)
        $dshBrush.Dispose()
        $cursor += $sz.Width - (S 1)
        $sz = $g.MeasureString('/', $script:ResFont)
        $g.DrawString('/', $script:ResFont, $mute,
            [System.Drawing.RectangleF]::new($cursor, $y, $sz.Width + 1, $rowH), $fmt)
        $cursor += $sz.Width - (S 2)
        $totBrush = New-Object System.Drawing.SolidBrush($it.TotColor)
        $sz = $g.MeasureString($it.Tot, $script:ResFont)
        $g.DrawString($it.Tot, $script:ResFont, $totBrush,
            [System.Drawing.RectangleF]::new($cursor, $y, $sz.Width + $gap, $rowH), $fmt)
        $totBrush.Dispose()
    }

    $mute.Dispose(); $fmt.Dispose()
})

$script:form.Controls.Add($script:resLine)

$sep1 = New-Object System.Windows.Forms.Panel
$sep1.Location  = New-Object System.Drawing.Point((S 194), (S 118))
$sep1.Size      = New-Object System.Drawing.Size(1, (S 92))
$sep1.BackColor = $C.Line
$script:form.Controls.Add($sep1)

$sep2 = New-Object System.Windows.Forms.Panel
$sep2.Location  = New-Object System.Drawing.Point((S 341), (S 118))
$sep2.Size      = New-Object System.Drawing.Size(1, (S 92))
$sep2.BackColor = $C.Line
$script:form.Controls.Add($sep2)

# ---- 第 2 块：浏览器 ----
# 先读上次保存的浏览器选择，再建按钮，避免首帧闪回默认值
Load-PanelSettings

$labBrowser = New-Object System.Windows.Forms.Label
$labBrowser.Text      = '浏览器'
$labBrowser.Font      = New-Font 9.5
$labBrowser.ForeColor = $C.TextMute
$labBrowser.BackColor = $C.Paper
$labBrowser.TextAlign = [System.Drawing.ContentAlignment]::MiddleLeft
$labBrowser.Location  = New-Object System.Drawing.Point((S 211), (S 118))
$labBrowser.Size      = New-Object System.Drawing.Size((S 114), (S 18))
$script:form.Controls.Add($labBrowser)

$script:segBrowser = New-Object System.Windows.Forms.Panel
$script:segBrowser.Location  = New-Object System.Drawing.Point((S 211), (S 138))
$script:segBrowser.Size      = New-Object System.Drawing.Size((S 108), (S 72))
$script:segBrowser.BackColor = $C.Paper
$script:segBrowser.TabStop   = $false
Enable-DoubleBuffer $script:segBrowser

$script:BrowserFont = New-Font 12 ([System.Drawing.FontStyle]::Bold)
$script:BrowserIconSize = [int]($script:BrowserFont.Height * 0.9)
$script:edgeIcon = Get-BrowserIconBitmap 'edge' $script:BrowserIconSize
$script:chromeIcon = Get-BrowserIconBitmap 'chrome' $script:BrowserIconSize

$script:btnBrowserEdge = New-FlatButton (S 0) (S 0) (S 108) (S 28) 'Edge' `
    $C.Paper $C.TextSub $C.AccentSoft -Size 12 -OnClick { Set-WebBrowser 'edge' }
$script:btnBrowserEdge.TabIndex = 6
$script:btnBrowserEdge.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$script:btnBrowserEdge.FlatAppearance.BorderSize = 0
$script:btnBrowserEdge.TextAlign = [System.Drawing.ContentAlignment]::MiddleLeft
$script:btnBrowserEdge.ImageAlign = [System.Drawing.ContentAlignment]::MiddleLeft
$script:btnBrowserEdge.TextImageRelation = [System.Windows.Forms.TextImageRelation]::ImageBeforeText
$script:btnBrowserEdge.Padding = New-Object System.Windows.Forms.Padding(0)
$script:btnBrowserEdge.Image = $script:edgeIcon
$script:segBrowser.Controls.Add($script:btnBrowserEdge)

$script:btnBrowserChrome = New-FlatButton (S 0) (S 42) (S 108) (S 28) 'Chrome' `
    $C.Paper $C.TextSub $C.AccentSoft -Size 12 -OnClick { Set-WebBrowser 'chrome' }
$script:btnBrowserChrome.TabIndex = 7
$script:btnBrowserChrome.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$script:btnBrowserChrome.FlatAppearance.BorderSize = 0
$script:btnBrowserChrome.TextAlign = [System.Drawing.ContentAlignment]::MiddleLeft
$script:btnBrowserChrome.ImageAlign = [System.Drawing.ContentAlignment]::MiddleLeft
$script:btnBrowserChrome.TextImageRelation = [System.Windows.Forms.TextImageRelation]::ImageBeforeText
$script:btnBrowserChrome.Padding = New-Object System.Windows.Forms.Padding(0)
$script:btnBrowserChrome.Image = $script:chromeIcon
$script:segBrowser.Controls.Add($script:btnBrowserChrome)

$script:form.Controls.Add($script:segBrowser)
Update-BrowserUi

# ---- 第 3 块：账户余额（刷新 + 充值） ----
$script:labBalCap = New-Object System.Windows.Forms.Label
$script:labBalCap.Text      = '账户余额'
$script:labBalCap.Font      = New-Font 9.5
$script:labBalCap.ForeColor = $C.TextMute
$script:labBalCap.BackColor = $C.Paper
$script:labBalCap.TextAlign = [System.Drawing.ContentAlignment]::MiddleLeft
$script:labBalCap.Location  = New-Object System.Drawing.Point((S 358), (S 118))
$script:labBalCap.Size      = New-Object System.Drawing.Size((S 170), (S 18))
$script:form.Controls.Add($script:labBalCap)

$script:btnRefresh = New-FlatButton (S 358) (S 186) (S 50) (S 24) '刷新' `
    $C.Surface $C.Accent $C.AccentSoft $C.Line 9 { Start-BalanceQuery; Update-Ui }
$script:btnRefresh.TabIndex = 1
$script:form.Controls.Add($script:btnRefresh)

$script:btnTopUp = New-FlatButton (S 414) (S 186) (S 44) (S 24) '充值' `
    $C.Paper $C.Accent $C.AccentSoft -Size 9 -OnClick { Open-TopUpPage }
$script:btnTopUp.TabIndex = 8
$script:form.Controls.Add($script:btnTopUp)

$script:labBal = New-Object System.Windows.Forms.Label
$script:labBal.Font      = New-Object System.Drawing.Font('Consolas', [float]26, [System.Drawing.FontStyle]::Bold, [System.Drawing.GraphicsUnit]::Point)
$script:labBal.ForeColor = $C.TextMain
$script:labBal.BackColor = $C.Paper
$script:labBal.TextAlign = [System.Drawing.ContentAlignment]::MiddleLeft
$script:labBal.AutoEllipsis = $true
$script:labBal.Location  = New-Object System.Drawing.Point((S 358), (S 136))
$script:labBal.Size      = New-Object System.Drawing.Size((S 170), (S 46))
$script:labBal.Text      = '—'
$script:form.Controls.Add($script:labBal)

$blocksLine = New-Hairline (S 0) (S 222) (S 546)
$script:form.Controls.Add($blocksLine)

# ---------------------------------------------------------------- 操作区 --
# 三行按钮，内边距 18、内容宽 510：
#   第一行  打开 Web UI（与重启面板同形，仅文字为蓝色，352）｜重启面板（冷雾白，148）
#   第二行  重启 DSH（蓝底白字，整行 510）
#   第三行  结束 DSH（白底红字，150）｜结束 DSH 并关闭面板（红底白字，350）—— 150:350 = 3:7
$script:btnPrimary = New-FlatButton (S 18) (S 236) (S 352) (S 54) '打开 Web UI' `
    $C.Surface $C.AccentDeep $C.AccentSoft -Border $C.Line -Size 12 -OnClick {
        if ($script:uiState -eq 'run') { Open-WebUi }
        elseif ($script:uiState -ne 'start') { Invoke-StartHarness }
    }
$script:btnPrimary.TabIndex = 0
$script:form.Controls.Add($script:btnPrimary)

$script:btnRestartPanel = New-FlatButton (S 380) (S 236) (S 148) (S 54) '重启面板' `
    $C.Surface $C.Ink $C.AccentSoft -Border $C.Line -Size 12 -OnClick { Restart-Panel }
$script:btnRestartPanel.TabIndex = 10
$script:form.Controls.Add($script:btnRestartPanel)

$script:btnRestart = New-FlatButton (S 18) (S 300) (S 510) (S 46) '重启 DSH' `
    $C.Accent $C.White $C.AccentDeep -Size 12 -OnClick { Restart-Harness }
$script:btnRestart.TabIndex = 2
$script:form.Controls.Add($script:btnRestart)

$script:btnStopOnly = New-FlatButton (S 18) (S 356) (S 150) (S 46) '结束 DSH' `
    $C.Paper $C.Danger $C.DangerSoft -Border $C.Line -Size 11.5 -OnClick { Stop-DshOnly }
$script:btnStopOnly.TabIndex = 3
$script:form.Controls.Add($script:btnStopOnly)

$script:btnExit = New-FlatButton (S 178) (S 356) (S 350) (S 46) '结束 DSH 并关闭面板' `
    $C.Danger $C.White $C.DangerDeep -Size 11.5 -OnClick { Exit-WithStop }
$script:btnExit.TabIndex = 4
$script:form.Controls.Add($script:btnExit)

$script:tipVersion = New-Object System.Windows.Forms.ToolTip
$script:tipVersion.SetToolTip($script:labVersion, '当前版本 ' + $script:dshVersion + '（来自 service.cmd 锁定的 checkout）· 点击检查更新（只检查，不升级）')
$script:tipRefresh = New-Object System.Windows.Forms.ToolTip
$script:tipRefresh.SetToolTip($script:btnRefresh, '余额每 90 秒自动刷新')

$script:tipBrowser = New-Object System.Windows.Forms.ToolTip
$script:tipBrowser.SetToolTip($labBrowser, '打开 Web UI 使用的浏览器；选择会被记住，重启面板后不变')
$script:tipBrowser.SetToolTip($script:btnBrowserEdge, '用 Edge 应用模式打开，独立窗口')
$script:tipBrowser.SetToolTip($script:btnBrowserChrome, '用 Chrome 应用模式打开，独立窗口')

$script:tipRes = New-Object System.Windows.Forms.ToolTip
$script:tipRes.SetToolTip($script:resLine, '格式：DSH/总；鼠标停留查看 GB 明细')
$script:tipTopUp = New-Object System.Windows.Forms.ToolTip
$script:tipTopUp.SetToolTip($script:btnTopUp, '打开 DeepSeek 充值页')
$script:tipDsStatus = New-Object System.Windows.Forms.ToolTip
$script:tipDsStatus.SetToolTip($script:labDsStatus, 'API 服务状态（DeepSeek 官方公开 JSON，未调用模型）· 点击状态词立即刷新，每 90 秒自动刷新')
$script:tipDsStatus.SetToolTip($script:labDsPrefix, 'API 服务状态（DeepSeek 官方公开 JSON，未调用模型）· 点击状态词立即刷新，每 90 秒自动刷新')
$script:tipExit = New-Object System.Windows.Forms.ToolTip
$script:tipExit.SetToolTip($script:btnExit, '结束 DSH 服务并关闭面板')
$script:tipStopOnly = New-Object System.Windows.Forms.ToolTip
$script:tipStopOnly.SetToolTip($script:btnStopOnly, '只结束 DSH 服务并关闭 Web UI，面板保持打开')
$script:tipRestart = New-Object System.Windows.Forms.ToolTip
$script:tipRestart.SetToolTip($script:btnRestart, '重启 DSH 服务，会话记录与密钥不会丢失')
$script:tipRestartPanel = New-Object System.Windows.Forms.ToolTip
$script:tipRestartPanel.SetToolTip($script:btnRestartPanel, '只重启控制面板窗口，不重启 DSH 服务')

# ============================================================== 界面刷新 ==

function Update-Ui {
    # 这里每 3 秒被 statusTimer 调用一次。**绝不能**在这里直接调 Get-ServicePid：
    # 它内部的 Get-NetTCPConnection 单次要 350~930 ms，会把 UI 线程按住半秒多，
    # 导致落在该窗口内的任务栏点击"没反应 + 响提示音"（2026-11-09 实测根因）。
    # 改为：先用约 11 ms 的端口探测判断状态，只在需要知道 PID 时才做一次慢查询。
    $listening = Test-HarnessListening

    if ($listening) {
        # 已知 PID 但进程已经换了（在面板外重启过服务）：清掉缓存，下一拍重查
        if ($script:svcPid -gt 0 -and -not (Test-PidAlive $script:svcPid)) {
            $script:svcPid   = 0
            $script:svcStart = $null
            # 旧服务进程已经退出：可能被插件页「立即重启」等外部方式换成了新进程。
            # 不再视为本面板启动/持有的服务，并丢弃旧令牌，稍后按新进程重新解析。
            $script:managed  = $false
            $script:svcProc  = $null
            $script:webUrl   = $null
        }
        if ($script:svcPid -eq 0) {
            # 面板自己拉起的服务：直接用启动时持有的根进程 PID（cmd 根进程与整棵
            # node/dsh 子进程同生共死），省掉首次 Get-NetTCPConnection 的 350~930ms 阻塞。
            if ($script:managed -and $script:svcProc) {
                try {
                    $rootPid = [int]$script:svcProc.Id
                    if ($rootPid -gt 0 -and (Test-PidAlive $rootPid)) {
                        $script:svcPid   = $rootPid
                        if (-not $script:svcStart) { $script:svcStart = $script:svcProc.StartTime }
                    }
                } catch { }
            }
            if ($script:svcPid -eq 0) {
                $newPid = Get-ServicePid
                if ($newPid -ne 0) {
                    $script:svcPid = $newPid
                    try { $script:svcStart = (Get-Process -Id $newPid).StartTime } catch { $script:svcStart = Get-Date }
                    if (-not $script:managed) { $script:webUrl = Get-UrlFromLog }
                }
            }
        }
        $script:uiState        = 'run'
        $script:startupFailed  = $false
        $phase = Update-WebUiPhase
        if ($phase -eq 'idle') {
            # 大字位置直接显示运行中会话数（替代原来的“运行中”）
            if ($script:runningSessionCount -gt 0) {
                $script:labStatus.Text = [string]$script:runningSessionCount + '个会话运行中'
            } else {
                $script:labStatus.Text = '当前无会话运行'
            }
            $detail = $(if ($script:svcPid -gt 0) { 'PID ' + $script:svcPid } else { 'PID 识别中' })
            if ($script:svcStart) { $detail += '  ' + (Format-Uptime $script:svcStart) }
            $script:labDetail.Text = $detail
        } else {
            # 服务已监听但 Web UI 还没出现：大字一直保持“启动中”，小字描述阶段
            $script:labStatus.Text = '启动中'
            $script:labDetail.Text = $(if ($phase -eq 'ready') { 'Web UI 未打开，点击「打开 Web UI」' }
                                       elseif ($script:webUrl) { '正在打开 Web UI…' }
                                       elseif ($script:startupStage) { $script:startupStage }
                                       else { '正在等待访问令牌…' })
        }
    } else {
        $script:svcPid = 0
        if ($script:uiState -ne 'start') {
            $script:uiState = 'stop'
            if ($script:startupFailed) {
                $script:labStatus.Text = '启动失败'
                $script:labDetail.Text = '请查看 logs\panel-service.log'
            } else {
                $script:labStatus.Text = '已停止'
                $script:labDetail.Text = '点击下方按钮启动服务'
            }
        } else {
            # 启动过程由 serviceStartTimer 的 250ms 轮询维护 stage/elapsed
            $script:labStatus.Text = '启动中'
            $script:labDetail.Text = $(if ($script:startupStage) { $script:startupStage }
                                       else { '正在启动服务进程…' })
        }
    }

    # “正在重启”时不显示状态详情行；重启结束、状态切回启动/运行后恢复。
    $script:labDetail.Visible = ($script:labStatus.Text -ne '正在重启')

    # 余额区（不再显示更新时间或“获取中”；余额不足时把提示放在标题上）
    switch ($script:balanceState) {
        'ok' {
            $sym = Get-CurrencySymbol $script:balCurrency
            $script:labBal.Text = ('{0}{1}' -f $sym, $script:balTotal)
            if ($script:balAvailable -eq $false) {
                $script:labBal.ForeColor = $C.Danger
                $script:labBalCap.Text      = '账户余额不足'
                $script:labBalCap.ForeColor = $C.Danger
            } else {
                $script:labBal.ForeColor = $C.TextMain
                $script:labBalCap.Text      = '账户余额'
                $script:labBalCap.ForeColor = $C.TextMute
            }
        }
        'idle' {
            $script:labBal.Text      = '—'
            $script:labBal.ForeColor = $C.TextMute
            $script:labBalCap.Text      = '账户余额'
            $script:labBalCap.ForeColor = $C.TextMute
        }
        'nokey' {
            $script:labBal.Text      = '未配置密钥'
            $script:labBal.ForeColor = $C.TextMute
            $script:labBalCap.Text      = '账户余额'
            $script:labBalCap.ForeColor = $C.TextMute
        }
        default {
            $script:labBal.Text      = '获取失败'
            $script:labBal.ForeColor = $C.TextMute
            $script:labBalCap.Text      = '账户余额'
            $script:labBalCap.ForeColor = $C.TextMute
        }
    }

    # 版本块检查状态
    switch ($script:verState) {
        'checking' {
            $script:labUpdateMsg.Text      = '检查中…'
            $script:labUpdateMsg.ForeColor = $C.TextMute
        }
        'latest' {
            if ($script:dshVersion -eq '未知') { $script:labUpdateMsg.Text = '最新 ' + $script:verLatest }
            else { $script:labUpdateMsg.Text = '已是最新' }
            $script:labUpdateMsg.ForeColor = $C.Green
        }
        'outdated' {
            $script:labUpdateMsg.Text      = 'latest:' + $script:verLatest
            $script:labUpdateMsg.ForeColor = $C.AccentDeep
        }
        'error' {
            $script:labUpdateMsg.Text      = '检查失败'
            $script:labUpdateMsg.ForeColor = $C.Danger
        }
        default {
            $script:labUpdateMsg.Text      = ''
        }
    }

    # 主操作 / 次操作随运行状态切换
    switch ($script:uiState) {
        'run' {
            if ($script:webUiPhase -eq 'waiting' -or $script:webUiPhase -eq 'opening') {
                $script:btnPrimary.Text = '启动中…'
                if ($script:startupElapsed -gt 0) {
                    $script:btnPrimary.Text = '启动中…' + $script:startupElapsed + 's'
                }
                $script:btnPrimary.Enabled  = $true
                $script:btnPrimary.BackColor = $C.Gray
                $script:btnPrimary.ForeColor = $C.White
                $script:btnPrimary.FlatAppearance.MouseOverBackColor = $C.Gray
                $script:btnPrimary.FlatAppearance.MouseDownBackColor = $C.Gray
                $script:btnPrimary.FlatAppearance.BorderColor = $C.Gray
            } else {
                $script:btnPrimary.Text     = '打开 Web UI'
                $script:btnPrimary.Enabled  = $true
                $script:btnPrimary.BackColor = $C.Surface
                $script:btnPrimary.ForeColor = $C.AccentDeep
                $script:btnPrimary.FlatAppearance.MouseOverBackColor = $C.AccentSoft
                $script:btnPrimary.FlatAppearance.MouseDownBackColor = $C.AccentSoft
                $script:btnPrimary.FlatAppearance.BorderColor = $C.Line
            }
            $script:btnRestart.Enabled = $true
            $script:btnRestart.Text    = '重启 DSH'
            $script:btnRestartPanel.Enabled = $true
            $script:btnStopOnly.Enabled = $true
            $script:btnStopOnly.Text    = '结束 DSH'
            $script:btnExit.Enabled    = $true
            $script:btnExit.Text       = '结束 DSH 并关闭面板'
        }
        'start' {
            # 故意保持 Enabled，否则 WinForms 会把文字强制画成灰色、对比度很差；
            # 点击回调里已有 uiState -eq 'start' 的守卫，不会误触发。
            $script:btnPrimary.Text     = '启动中…'
            if ($script:startupElapsed -gt 0) {
                $script:btnPrimary.Text = '启动中…' + $script:startupElapsed + 's'
            }
            $script:btnPrimary.Enabled  = $true
            $script:btnPrimary.BackColor = $C.Gray
            $script:btnPrimary.ForeColor = $C.White
            $script:btnPrimary.FlatAppearance.MouseOverBackColor = $C.Gray
            $script:btnPrimary.FlatAppearance.MouseDownBackColor = $C.Gray
            $script:btnPrimary.FlatAppearance.BorderColor = $C.Gray
            $script:btnRestart.Enabled  = $false
            # 启动途中重启面板会让新实例误以为服务没起来，可能重复拉起；此阶段禁用。
            $script:btnRestartPanel.Enabled = $false
            $script:btnStopOnly.Enabled = $true
            $script:btnStopOnly.Text    = '结束 DSH'
            $script:btnExit.Enabled     = $true
            $script:btnExit.Text        = '关闭面板'
        }
        default {
            $script:btnPrimary.Text     = '启动服务'
            $script:btnPrimary.Enabled  = $true
            $script:btnPrimary.BackColor = $C.Surface
            $script:btnPrimary.ForeColor = $C.AccentDeep
            $script:btnPrimary.FlatAppearance.MouseOverBackColor = $C.AccentSoft
            $script:btnPrimary.FlatAppearance.MouseDownBackColor = $C.AccentSoft
            $script:btnPrimary.FlatAppearance.BorderColor = $C.Line
            $script:btnRestart.Enabled  = $false
            $script:btnRestartPanel.Enabled = $true
            $script:btnStopOnly.Enabled = $false
            $script:btnStopOnly.Text    = '结束 DSH'
            $script:btnExit.Enabled     = $true
            $script:btnExit.Text        = '关闭面板'
        }
    }

    # API 服务状态（DeepSeek 官方公开 JSON，不调用模型）
    # 前缀「API服务状态」固定为灰色；这里只设置后面的状态词与语义色。
    # 刷新期间沿用上一次状态词，不显示「获取中…」等加载提示。
    switch ($script:dsStatusState) {
        'ok' {
            $dsText = '正常'
            $dsColor = $C.Green
        }
        'degraded' {
            $dsText = '性能下降'
            $dsColor = $C.Amber
        }
        'maintenance' {
            $dsText = '维护中'
            $dsColor = $C.Amber
        }
        'outage' {
            $dsText = '异常'
            $dsColor = $C.Danger
        }
        'error' {
            $dsText = '获取失败'
            $dsColor = $C.Danger
        }
        default {
            $dsText = '待刷新'
            $dsColor = $C.TextMute
        }
    }
    $script:labDsStatus.Text = $dsText
    $script:labDsStatus.ForeColor = $dsColor
    $dsTip = $script:dsStatusDetail + "`n点击状态词立即刷新；每 " + $script:DsStatusInterval + " 秒自动刷新。"
    if ($dsTip -ne $script:dsStatusTipText) {
        $script:tipDsStatus.SetToolTip($script:labDsStatus, $dsTip)
        $script:tipDsStatus.SetToolTip($script:labDsPrefix, $dsTip)
        $script:dsStatusTipText = $dsTip
    }

    # 资源占用（性能采样在 Update-ResourceMetrics 里完成）
    Update-ResourceUi

    # 状态灯只在状态切换时重画；每 3 秒无条件 Invalidate 会让圆点闪一下。
    $dotKey = $script:uiState + '|' + $script:webUiPhase
    if ($script:lastDotState -ne $dotKey) {
        $script:lastDotState = $dotKey
        try { $script:header.Invalidate() } catch { }
    }
}

# ============================================================== 定时器 ==

# 状态轮询：每 3 秒检查端口与余额任务
$script:statusTimer = New-Object System.Windows.Forms.Timer
$script:statusTimer.Interval = 3000
$script:statusTimer.Add_Tick({ Receive-VersionResult; Receive-DsStatusResult; Receive-BalanceResult; Receive-DiskUsageScan; Update-ResourceMetrics; Update-Ui })

# 余额自动刷新
$script:balTimer = New-Object System.Windows.Forms.Timer
$script:balTimer.Interval = $script:BalanceInterval * 1000
$script:balTimer.Add_Tick({ Start-BalanceQuery; Update-Ui })

# API 服务状态自动刷新（每 90 秒）。刷新期间保留上一次状态词，不显示加载提示；
# 手动点击状态词走同一个函数，若上一次请求尚未完成则直接忽略，不会并发重复查询。
$script:dsTimer = New-Object System.Windows.Forms.Timer
$script:dsTimer.Interval = $script:DsStatusInterval * 1000
$script:dsTimer.Add_Tick({ Start-DsStatusQuery })

# 服务启动轮询（250ms）：替代原先在 UI 线程里 Start-Sleep(1s)+DoEvents 的同步等待，
# 使启动期界面保持可响应、心跳不再出现 1000ms 级别的周期性卡顿。
$script:serviceStartTimer = New-Object System.Windows.Forms.Timer
$script:serviceStartTimer.Interval = 250
$script:serviceStartTimer.Add_Tick({ Update-HarnessStartup })

# 左上角「运行中会话数」：250ms 检查后台结果，每 3 秒最多发起一次 session/list 查询。
$script:sessionTimer = New-Object System.Windows.Forms.Timer
$script:sessionTimer.Interval = 250
$script:sessionTimer.Add_Tick({ Update-RunningSessionPoll })

# 启动读秒：1 秒一次，只更新主按钮的“启动中…Ns”，不跑完整 Update-Ui
$script:startupTimer = New-Object System.Windows.Forms.Timer
$script:startupTimer.Interval = 1000
$script:startupTimer.Add_Tick({
    if ($script:webUiPhase -ne 'waiting' -and $script:webUiPhase -ne 'opening') { return }
    if (-not $script:startupStartedAt) { return }
    $e = [int]((Get-Date) - $script:startupStartedAt).TotalSeconds
    if ($e -ne $script:startupElapsed) {
        $script:startupElapsed = $e
        $script:btnPrimary.Text = '启动中…' + $e + 's'
    }
})

# 动效：16ms 推进所有悬停过渡（约 60fps，约 120ms 完成）
$script:animTimer = New-Object System.Windows.Forms.Timer
$script:animTimer.Interval = 16
$script:lastAnimTick = 0
$script:animTimer.Add_Tick({
    # UI 线程心跳检测：本回调每 16ms 触发一次。实际间隔明显超出 = UI 线程被阻塞，
    # 外部表现就是"连续点任务栏图标没反应"。只记录 >300ms 的异常，平时不写日志。
    $nowTicks = [Environment]::TickCount
    if ($script:lastAnimTick -gt 0) {
        $gap = $nowTicks - $script:lastAnimTick
        if ($gap -gt 300) { Write-Log ('UI 线程卡顿 ' + $gap + ' ms') }
    }
    $script:lastAnimTick = $nowTicks
    # 只在确实要改 Hover 值时才 Invalidate。否则悬停结束后，已登记控件会被以
    # 每秒 60 次的频率无意义重绘（定时器本身不停，但回调变成纯粹的空转检查）。
    $keys = @($script:AnimTargets.Keys)
    for ($i = 0; $i -lt $keys.Count; $i++) {
        $ctl = $keys[$i]
        if ($null -eq $ctl) { continue }
        $target = [double]$script:AnimTargets[$ctl]
        $cur    = [double]$ctl.Tag.Hover
        if ([Math]::Abs($target - $cur) -lt 0.02) {
            # 已到位但值还没归位：补最后一步，之后不再重绘
            if ([Math]::Abs($cur - $target) -gt 0.0001) {
                $ctl.Tag.Hover = $target
                $ctl.Invalidate()
            }
            continue
        }
        # 指数缓动：越接近目标越慢，观感柔和
        $ctl.Tag.Hover = $cur + ($target - $cur) * 0.35
        $ctl.Invalidate()
    }
})

# ============================================================== 窗口事件 ==

# 窗口状态跟踪（2026-11-09 新增，用于排查"任务栏图标连续点击失效"）。
# 每次最小化/恢复都会触发 Resize；只记录状态变化，平时不写日志。
# 三种可能原因靠它区分：
#   ① 双击被系统当成两次切换 → 日志里能看到 Minimized→Normal 成对出现
#   ② 系统在动画期丢消息     → 只记录到一次转换，后续点击完全没有日志
#   ③ 我们的 UI 线程被阻塞   → 配合上面 animTimer 里的"UI 线程卡顿"记录定位
$script:lastWinState = $script:form.WindowState
$script:form.Add_Resize({
    $st = $script:form.WindowState
    if ($st -ne $script:lastWinState) {
        $script:lastWinState = $st
        Write-Log ('窗口状态 -> ' + $st + '  @' + (Get-Date).ToString('HH:mm:ss.fff'))
    }
})

# ===================================================== 任务栏系统命令接管 ==
# 背景（2026-11-09 实测确认）：任务栏上对同一个图标快速连点，当两次点击间隔
# 小于系统双击阈值（本机 GetDoubleClickTime() = 500 ms）时，系统会把第二下
# 判成"双击任务栏按钮"，并下发 SC_MAXIMIZE / SC_RESTORE 这类系统命令。
#
# 本窗体是 FixedSingle 且 MaximizeBox=$false，无法最大化；DefWindowProc 对
# "当前不适用"的系统命令的处理是：**响一声系统提示音，然后什么都不做**。
# 外部表现就是用户实测到的"每隔几次点一下没反应，同时听到 Windows 报错音"。
# 数据佐证：34 次点击中 3 次失灵，间隔分别为 486/483/487 ms（都 < 500 ms）；
# 而间隔 ≥500 ms 的 25 次点击，0 次失灵。
#
# 处理：自己接管 WM_SYSCOMMAND 的最小化/最大化/还原三条命令，主动设置
# WindowState 并吞掉消息（不再落到 DefWindowProc），因此不会再响提示音、
# 也不会再出现"点了没反应"。双击（SC_MAXIMIZE）按用户预期解释为"最小化"。
# 其余系统命令（如 SC_CLOSE）一律放行，保持关闭逻辑不变。
if (-not ('DshSysMenu' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.IO;
using System.Windows.Forms;
public class DshSysMenu : NativeWindow {
    public static string LogPath = null;
    public Form Target = null;
    const int WM_SYSCOMMAND = 0x0112;
    const int SC_MINIMIZE = 0xF020;
    const int SC_MAXIMIZE = 0xF030;
    const int SC_RESTORE  = 0xF120;
    static void Log(string s) {
        try {
            if (LogPath != null) {
                File.AppendAllText(LogPath, DateTime.Now.ToString("HH:mm:ss.fff") + "  " + s + Environment.NewLine);
            }
        } catch { }
    }
    protected override void WndProc(ref Message m) {
        if (m.Msg == WM_SYSCOMMAND && Target != null) {
            int cmd = (int)(m.WParam.ToInt64() & 0xFFF0);
            if (cmd == SC_MINIMIZE) {
                Log("SC_MINIMIZE -> minimized");
                Target.WindowState = FormWindowState.Minimized;
                m.Result = IntPtr.Zero;
                return;
            }
            if (cmd == SC_MAXIMIZE) {
                Log("SC_MAXIMIZE -> minimized (intercepted: no maximize, no beep)");
                Target.WindowState = FormWindowState.Minimized;
                m.Result = IntPtr.Zero;
                return;
            }
            if (cmd == SC_RESTORE) {
                Log("SC_RESTORE -> restored");
                Target.WindowState = FormWindowState.Normal;
                m.Result = IntPtr.Zero;
                return;
            }
            Log("SC_OTHER 0x" + cmd.ToString("X4") + " (passthrough)");
        }
        base.WndProc(ref m);
    }
}
'@ -ReferencedAssemblies System.Windows.Forms
}
$script:sysMenu = New-Object DshSysMenu
$script:sysMenu.Target = $script:form
[DshSysMenu]::LogPath = (Join-Path $script:LogDir 'panel-syscmd.log')
$script:form.Add_Shown({
    try { $script:sysMenu.AssignHandle($script:form.Handle) }
    catch { Write-Log ('系统命令接管失败: ' + $_.Exception.Message) }
    Start-DsStatusQuery
})

# 关闭事件：右上角 X 已移除（ControlBox=false），这里只处理非按钮途径的关闭。
# 关键：用字符串比较关闭原因，绝不引用枚举类型字面量。
# 之前误写成 [System.Windows.Forms.FormCloseReason]，而 .NET 中该枚举的
# 正确名称是 CloseReason（不嵌套在 Form 下），导致每次触发关闭事件都抛
# "找不到类型 [System.Windows.Forms.FormCloseReason]" 的未处理异常。
$script:form.Add_FormClosing({
    param($s, $e)
    if ($script:exiting) { return }                     # 已确认过，放行
    $reason = "$($e.CloseReason)"
    if ($reason -eq 'WindowsShutDown' -or
        $reason -eq 'ApplicationExitCall' -or
        $reason -eq 'TaskManagerClosing') {
        Stop-HarnessService                             # 非用户发起：静默停服务后退出，不弹框
        $null = Close-WebUiBrowser                      # 服务已停，一并关掉 Web UI 页面
        return
    }
    # 用户发起的关闭（Alt+F4 等）：与次操作结束按钮一致，先二次确认
    $e.Cancel = $true
    try {
        $mi = [System.Windows.Forms.MethodInvoker]{ Exit-WithStop }
        $null = $script:form.BeginInvoke($mi)
    } catch {
        Exit-WithStop                                   # 兜底：同步走确认流程
    }
})

$script:form.Add_FormClosed({
    try { $script:statusTimer.Stop() } catch { }
    try { $script:balTimer.Stop() } catch { }
    try { $script:dsTimer.Stop() } catch { }
    try { $script:serviceStartTimer.Stop() } catch { }
    try { $script:sessionTimer.Stop() } catch { }
    try { $script:animTimer.Stop() } catch { }
    try { if ($script:balPs) { $script:balPs.Dispose() } } catch { }
    try { if ($script:balRs) { $script:balRs.Dispose() } } catch { }
    try { if ($script:verPs) { $script:verPs.Dispose() } } catch { }
    try { if ($script:verRs) { $script:verRs.Dispose() } } catch { }
    try { if ($script:diskScanPs) { $script:diskScanPs.Dispose() } } catch { }
    try { if ($script:diskScanRs) { $script:diskScanRs.Dispose() } } catch { }
    try { if ($script:sessPs) { $script:sessPs.Dispose() } } catch { }
    try { if ($script:sessRs) { $script:sessRs.Dispose() } } catch { }
    Write-Log '面板已关闭'
})

# ============================================================== 启动流程 ==

# 单实例检测：用命名互斥体，而不是按窗口标题 FindWindow。
# 原因：旧方案给 Windows Terminal 设的标题恰好也是 "DeepSeek Harness"，
# 若按标题查重，旧终端窗口还在时新面板会误判为"已运行"而直接退出。
# 互斥体与窗口标题完全解耦，进程退出时自动释放，不会残留死锁。
$createdNew = $false
$script:singleInstance = New-Object System.Threading.Mutex($true, 'DshPanel_SingleInstance', [ref]$createdNew)
if (-not $createdNew) {
    # 已有一个面板实例在跑：把它唤到前台，而不是再开一个
    $existing = [Dsh.Win32]::FindWindow($null, $script:WinTitle)
    if ($existing -ne [IntPtr]::Zero) {
        try {
            if ([Dsh.Win32]::IsIconic($existing)) { [void][Dsh.Win32]::ShowWindow($existing, 9) }
            [void][Dsh.Win32]::SetForegroundWindow($existing)
        } catch { }
    }
    return
}

Write-Log ('面板启动 缩放=' + $script:Scale)
$script:statusTimer.Start()
$script:balTimer.Start()
$script:dsTimer.Start()
$script:sessionTimer.Start()
$script:startupTimer.Start()
$script:animTimer.Start()
Update-ResourceMetrics

if (-not (Test-HarnessListening)) {
    # 服务未运行：自动拉起。Web UI 的自动打开由面板负责（service.cmd 传了 --no-open）。
    $script:uiState        = 'start'
    $script:labStatus.Text = '正在启动'
    $script:labDetail.Text = '正在准备启动…'
    $script:form.Add_Shown({
        [System.Windows.Forms.Application]::DoEvents()
        Invoke-StartHarness          # 异步拉起服务；端口/令牌轮询与自动开页由 serviceStartTimer 推进
        Start-BalanceQuery
        Update-Ui
    })
} else {
    # 服务已在运行（上一次未正常结束）：接管显示，不重启它。
    #
    # 此时 dsh 的自动开页发生在**上一次**服务启动时，本轮面板启动不会再触发，
    # 所以这里由面板补一次——接管路径不会与 dsh 冲突（dsh 这轮没开页）。
    $script:svcPid = Get-ServicePid
    try { $script:svcStart = (Get-Process -Id $script:svcPid).StartTime } catch { $script:svcStart = Get-Date }
    $script:managed = $false
    $script:webUrl  = Get-UrlFromLog
    $script:uiState = 'run'
    $script:form.Add_Shown({
        # 先判断是否已有应用窗口，避免第一拍 Update-Ui 闪一下“运行中”
        $alreadyOpen = $false
        try {
            $bn = @('msedge', 'chrome', 'firefox', 'brave', 'opera', 'vivaldi', '360se', '360Chrome')
            $alreadyOpen = @(Get-Process -ErrorAction SilentlyContinue |
                Where-Object { $bn -contains $_.ProcessName -and $_.MainWindowTitle -match $script:WebUiTitlePattern }).Count -gt 0
        } catch { }
        if ($alreadyOpen) {
            $script:webUiPhase        = 'idle'
            $script:webUiPhaseStarted = $null
        } else {
            $script:startupStartedAt = Get-Date
            $script:startupElapsed   = 0
            $script:webUiPhase        = 'opening'
            $script:webUiPhaseStarted = Get-Date
            $script:webUiLaunchDone   = $false
        }

        Start-BalanceQuery
        Update-Ui
        Start-DiskUsageScan
        [System.Windows.Forms.Application]::DoEvents()
        if ($alreadyOpen) {
            Write-Log '接管已有服务：检测到 Web UI 页面已打开，跳过自动打开'
        } else {
            $null = Open-WebUiWhenReady
        }
    })
    Write-Log ('接管已在运行的服务 PID=' + $script:svcPid)
}

[void]$script:form.ShowDialog()
