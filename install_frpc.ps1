# ============================================================
# FRP 客户端一键安装脚本 (Windows)
# 功能：安装 frpc 为 Windows 服务（NSSM 管理），开机自启 + 异常重启
# 用法：右键以管理员身份运行 PowerShell，然后执行：
#       Set-ExecutionPolicy Bypass -Scope Process -Force
#       .\install_frpc.ps1
# ============================================================

$ErrorActionPreference = "Stop"

# 颜色输出函数
function Info($msg)  { Write-Host "[INFO] $msg" -ForegroundColor Green }
function Warn($msg)  { Write-Host "[WARN] $msg" -ForegroundColor Yellow }
function Error($msg) { Write-Host "[ERROR] $msg" -ForegroundColor Red }

Write-Host ""
Write-Host "==========================================" -ForegroundColor Cyan
Write-Host "  FRP 客户端一键安装 (Windows)" -ForegroundColor Cyan
Write-Host "==========================================" -ForegroundColor Cyan
Write-Host ""

# 检查管理员权限
$isAdmin = ([Security.Principal.WindowsPrincipal] [Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    Error "请以管理员身份运行 PowerShell！"
    pause
    exit 1
}

# 安装目录
$installDir = "C:\frp"
if (-not (Test-Path $installDir)) {
    New-Item -ItemType Directory -Path $installDir -Force | Out-Null
    Info "创建安装目录: $installDir"
}

# 复制文件
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
Copy-Item "$scriptDir\frpc.exe" "$installDir\frpc.exe" -Force
Copy-Item "$scriptDir\nssm.exe" "$installDir\nssm.exe" -Force
Info "已复制 frpc.exe 和 nssm.exe 到 $installDir"

# 输入配置
Write-Host ""
$serverAddr = Read-Host "FRP 服务器 IP（你的 VPS 地址）"
if ([string]::IsNullOrWhiteSpace($serverAddr)) {
    Error "服务器 IP 不能为空"
    exit 1
}

$serverPort = Read-Host "FRP 服务器端口 [7000]"
if ([string]::IsNullOrWhiteSpace($serverPort)) { $serverPort = "7000" }

$authToken = Read-Host "FRP 认证 token（和服务器 /etc/frp/token 一致）"
if ([string]::IsNullOrWhiteSpace($authToken)) {
    Error "token 不能为空"
    exit 1
}

$serviceName = Read-Host "Windows 服务名 [frpc]"
if ([string]::IsNullOrWhiteSpace($serviceName)) { $serviceName = "frpc" }

# 生成 frpc.toml
$frpcToml = @"
serverAddr = "$serverAddr"
serverPort = $serverPort

auth.method = "token"
auth.token = "$authToken"

transport.tls.enable = true
transport.tcpMux = true
transport.tcpKeepalive = 7200

[[proxies]]
name = "rdp-tcp"
type = "tcp"
localIP = "127.0.0.1"
localPort = 3389
remotePort = 8023

[[proxies]]
name = "rdp-udp"
type = "udp"
localIP = "127.0.0.1"
localPort = 3389
remotePort = 8024

[[proxies]]
name = "jjz-relay"
type = "tcp"
localIP = "127.0.0.1"
localPort = 8790
remotePort = 8788
"@

Set-Content -Path "$installDir\frpc.toml" -Value $frpcToml -Encoding UTF8
Info "已生成 frpc.toml"

# 卸载旧服务（如果存在）
$existing = Get-Service -Name $serviceName -ErrorAction SilentlyContinue
if ($existing) {
    Warn "检测到旧服务 $serviceName，正在卸载..."
    & "$installDir\nssm.exe" stop $serviceName 2>$null
    & "$installDir\nssm.exe" remove $serviceName 2>$null
    Start-Sleep -Seconds 2
}

# 用 NSSM 安装服务
Info "安装 Windows 服务 ..."
& "$installDir\nssm.exe" install $serviceName "$installDir\frpc.exe" "-c `"$installDir\frpc.toml`"" | Out-Null

# 配置服务参数
& "$installDir\nssm.exe" set $serviceName DisplayName "FRP Client" | Out-Null
& "$installDir\nssm.exe" set $serviceName Description "FRP Client Service" | Out-Null
& "$installDir\nssm.exe" set $serviceName Start SERVICE_AUTO_START | Out-Null
& "$installDir\nssm.exe" set $serviceName AppDirectory $installDir | Out-Null
& "$installDir\nssm.exe" set $serviceName AppStdout "$installDir\frpc.log" | Out-Null
& "$installDir\nssm.exe" set $serviceName AppStderr "$installDir\frpc.log" | Out-Null
& "$installDir\nssm.exe" set $serviceName AppRotateFiles 1 | Out-Null
& "$installDir\nssm.exe" set $serviceName AppRotateBytes 10485760 | Out-Null
& "$installDir\nssm.exe" set $serviceName AppExit Default Restart | Out-Null
& "$installDir\nssm.exe" set $serviceName AppRestartDelay 3000 | Out-Null

Info "服务配置完成"

# 启动服务
Info "启动服务 ..."
Start-Service -Name $serviceName -ErrorAction SilentlyContinue

Start-Sleep -Seconds 3

$svc = Get-Service -Name $serviceName -ErrorAction SilentlyContinue
if ($svc -and $svc.Status -eq "Running") {
    Write-Host ""
    Write-Host "==========================================" -ForegroundColor Green
    Write-Host "  安装成功！" -ForegroundColor Green
    Write-Host "==========================================" -ForegroundColor Green
    Write-Host ""
    Write-Host "  服务名:   $serviceName"
    Write-Host "  安装目录: $installDir"
    Write-Host "  配置文件: $installDir\frpc.toml"
    Write-Host "  日志文件: $installDir\frpc.log"
    Write-Host ""
    Write-Host "  管理命令:"
    Write-Host "    Get-Service $serviceName          # 查看状态"
    Write-Host "    Restart-Service $serviceName       # 重启"
    Write-Host "    Stop-Service $serviceName          # 停止"
    Write-Host "    Start-Service $serviceName         # 启动"
    Write-Host "    Get-Content $installDir\frpc.log -Wait  # 实时日志"
    Write-Host ""
} else {
    Error "服务启动失败，请检查日志: $installDir\frpc.log"
}

pause
