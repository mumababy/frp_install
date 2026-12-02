# FRP 一键部署（服务端 + 客户端）

FRP 内网穿透一键部署方案，服务端 Linux + 客户端 Windows，开机自启 + 异常自动重启。

## 文件说明

### 服务端（Linux）

| 文件 | 说明 |
|------|------|
| `frp_install.sh` | 一键部署脚本：下载最新版 frps + 优化配置 + systemd 自管理 |

### 客户端（Windows）

| 文件 | 说明 |
|------|------|
| `install_frpc.ps1` | 一键安装脚本：NSSM 管理 frpc Windows 服务 |
| `frpc_template.toml` | 客户端配置模板（供参考） |

客户端二进制文件（frpc.exe、nssm.exe）见 [Release v1.0.0](https://github.com/mumababy/frp_install/releases/tag/v1.0.0)。

---

## 一、服务端部署（Linux）

### 前提

- Debian 11/12 或 Ubuntu 20.04+
- root 权限
- 服务器开放 7000 端口（TCP/KCP）和 7002 端口（UDP/QUIC）

### 步骤

```bash
# 1. 登录服务器
ssh root@你的服务器IP

# 2. 从 GitHub 下载脚本
wget https://raw.githubusercontent.com/mumababy/frp_install/main/frp_install.sh

# 3. 执行安装
bash frp_install.sh
```

### 安装过程中会依次询问

| 提示 | 填什么 | 默认值 |
|------|--------|--------|
| FRP 绑定端口 | TCP/KCP 连接端口 | 7000 |
| QUIC 端口 | UDP QUIC 端口 | 7002 |
| Web 面板端口 | 管理面板 | 7500 |
| Web 面板用户名 | 面板登录账号 | admin |
| Web 面板密码 | 面板登录密码 | 必填 |
| FRP 认证 token | 客户端连接用 | 必填 |
| 允许端口范围 | 客户端可绑定的端口 | 6000-61000 |

脚本会自动完成：安装依赖 → 下载最新版 frps → 生成优化配置 → 配置 systemd → 应用网络优化 → 设置日志轮转 → 启动服务。

### 安装完成后

- frps 自动启动，开机自启，异常自动重启
- Web 面板：`http://你的服务器IP:7500`
- 记住你输入的 **token**，客户端要用

### 管理命令

```bash
systemctl status frps      # 查看状态
systemctl restart frps     # 重启
journalctl -u frps -f     # 实时日志
tail -f /var/log/frps/frps.log  # 文件日志
```

---

## 二、客户端部署（Windows）

### 前提

- Windows 10/11
- 管理员权限

### 步骤

**第 1 步：下载文件**

用浏览器打开 [Release v1.0.0](https://github.com/mumababy/frp_install/releases/tag/v1.0.0)，下载以下两个文件：

- `frpc.exe`
- `nssm.exe`

然后用 PowerShell 下载安装脚本：

```powershell
# 先建文件夹
mkdir D:\frp
cd D:\frp

# 下载安装脚本
Invoke-WebRequest -Uri "https://raw.githubusercontent.com/mumababy/frp_install/main/install_frpc.ps1" -OutFile "install_frpc.ps1"
```

**第 2 步：以管理员身份打开 PowerShell**

- 在开始菜单搜索 `PowerShell`
- 右键 → **以管理员身份运行**

**第 3 步：运行安装脚本**

```powershell
# 允许脚本执行（只影响当前窗口，安全）
Set-ExecutionPolicy Bypass -Scope Process -Force

# 切换到文件所在目录
cd D:\frp

# 运行安装
.\install_frpc.ps1
```

**第 4 步：按提示输入**

| 提示 | 填什么 |
|------|--------|
| FRP 服务器 IP | 你的 VPS 地址（如 `192.168.1.100`） |
| FRP 端口 | 默认 7000，回车即可 |
| FRP 认证 token | 和服务端安装时输入的一致 |
| Windows 服务名 | 默认 frpc，回车即可 |

脚本会自动完成：复制文件到 `C:\frp` → 生成 frpc.toml → 安装 NSSM 服务 → 配置开机自启 → 启动服务。

### 管理命令

```powershell
Get-Service frpc              # 查看状态
Restart-Service frpc          # 重启
Stop-Service frpc             # 停止
Start-Service frpc            # 启动
Get-Content C:\frp\frpc.log -Wait  # 实时日志
C:\frp\nssm.exe remove frpc  # 卸载服务
```

---

## 三、代理配置说明

安装脚本默认包含三个代理：

| 代理 | 本地端口 | 远程端口 | 说明 |
|------|----------|----------|------|
| rdp-tcp | 3389 | 8023 | Windows 远程桌面 TCP |
| rdp-udp | 3389 | 8024 | Windows 远程桌面 UDP |
| jjz-relay | 8790 | 8788 | 自定义中继 |

如需修改，编辑 `C:\frp\frpc.toml`，然后 `Restart-Service frpc`。

---

## 四、优化项一览

### 服务端（frps.toml）

| 优化 | 说明 |
|------|------|
| QUIC 协议 | UDP 多路复用，低延迟（客户端需 v0.52.0+） |
| KCP 协议 | UDP 传输，高丢包环境更优 |
| TCP Mux | 连接复用，减少握手开销 |
| TLS 强制加密 | 所有连接强制 TLS |
| Token 文件 | 认证 token 存 `/etc/frp/token`（权限 600） |
| TCP Keepalive | 2 小时空闲不断连 |
| Prometheus | 监控指标（端口 7501，仅本地） |

### systemd 自管理

| 配置 | 说明 |
|------|------|
| Restart=always | 任何退出都自动重启 |
| RestartSec=3s | 3 秒快速重启 |
| StartLimitBurst=5 | 60 秒内最多重启 5 次（防重启风暴） |
| MemoryMax=256M | 内存上限 |
| PrivateTmp + NoNewPrivileges | 安全加固 |

### 客户端（NSSM）

| 配置 | 说明 |
|------|------|
| SERVICE_AUTO_START | 开机自启 |
| AppExit Default Restart | 异常自动重启 |
| AppRestartDelay 3000 | 3 秒重启延迟 |
| AppRotateFiles | 日志轮转（10MB） |

---

## 五、注意事项

- token 必须服务端和客户端一致
- 客户端 frpc 版本建议不低于 v0.52.0（支持 QUIC）
- 服务端脚本幂等，可安全重复运行
- 客户端脚本会自动卸载旧服务再安装，可安全重复运行
- 所有敏感信息（密码、token）通过运行时交互输入，不硬编码在文件里
