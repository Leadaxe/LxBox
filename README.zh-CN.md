# L×Box — 基于 sing-box 的 Android VPN 客户端

[English](README.md) | [Русский](README.ru.md) | **简体中文**

[![GitHub](https://img.shields.io/badge/GitHub-Leadaxe%2FLxBox-blue)](https://github.com/Leadaxe/LxBox)
[![License](https://img.shields.io/badge/License-GPLv3-blue.svg)](LICENSE)
[![Version](https://img.shields.io/github/v/release/Leadaxe/LxBox?label=version)](https://github.com/Leadaxe/LxBox/releases)

**新手只需一个按钮，高手几乎没有限制。**

**L×Box**（也写作 *LxBox*）是一款免费、开源的 **Android VPN 与代理客户端**，使用
[sing-box-lx](https://github.com/Leadaxe/sing-box-lx) 核心，即
[sing-box](https://sing-box.sagernet.org/) 的一个分支。

第一条安全隧道只需点一下即可建立，走免费的 Cloudflare WARP。无需配置，安装后就能使用。
订阅以普通链接的形式添加，添加后立即可用。

有经验的用户可以完全控制自己的网络流量：

- 17 种协议可以任意组合、同时运行，包括 WireGuard · AmneziaWG · Tailscale ·
  VLESS（Reality、XHTTP）· Shadowsocks · Trojan · VMess · Hysteria2 · TUIC · OpenVPN；
- 服务器自由搭配，支持多跳隧道链、负载均衡和自动选择服务器；
- 按应用、域名、IP 地址等条件分流；
- 精细的 DNS 控制；
- 网络流量分析与记录工具。

设置用到多深由你决定。没有广告，没有第三方统计分析，不需要 L×Box 账号。使用情况统计是可选的：
应用在首次启动时询问一次（Google Play 版和 GitHub 版默认勾选，F-Droid 版默认不勾选），之后可以随时关闭。
界面支持简体中文、英语和俄语。

<p align="center">
  <a href="https://f-droid.org/zh_Hans/packages/com.leadaxe.lxbox/"><img src="https://f-droid.org/badge/get-it-on.png" alt="从 F-Droid 获取 L×Box" height="80"></a>
  <a href="https://play.google.com/store/apps/details?id=com.leadaxe.lxbox"><img src="https://play.google.com/intl/en_us/badges/static/images/badges/en_badge_web_generic.png" alt="从 Google Play 获取 L×Box" height="80"></a>
  <a href="https://github.com/Leadaxe/LxBox/releases/latest"><img src="docs/badges/get-it-on-github.png" alt="从 GitHub 下载 L×Box APK" height="80"></a>
</p>

**[下载最新 APK](https://github.com/Leadaxe/LxBox/releases/latest)** | **[完整说明（英文）](README.md)** | **[用户指南（英文）](docs/USER_GUIDE.md)** | **[支持本项目（英文）](docs/DONATE.md)** | **[公共服务器列表（英文）](docs/PUBLIC_SOURCES.md)**

桌面端（Windows、macOS）：[Sing-Box Launcher](https://github.com/Leadaxe/singbox-launcher)

---

## L×Box 能做什么

- **同时运行 VLESS + WARP + Tailscale。** Android 只允许一个活动的 `VpnService`，所以 VLESS 应用、
  Cloudflare WARP 应用和 Tailscale 应用无法同时工作，最后启动的那个会占用隧道。L×Box 把三者作为
  outbound 和 endpoint 放进同一个核心，由路由规则决定流量走哪里。
- **代理之后再经过 WARP。** 流量先经过你的 VLESS 服务器，再经过 Cloudflare WARP，目标网站看不到你的
  VPS 地址。可以用**链**（在界面中逐跳搭建的多跳路径）实现，也可以用 **detour**（让一个节点经由另一个节点）
  实现。两种方式都会在生成配置之前接受检查，并带有环路检测和逐跳延迟诊断。
- **不装 Tailscale 应用，手机也能加入你的 tailnet。** `tailscale` endpoint 在核心内运行，支持 MagicDNS、
  exit node 和设备 ping。
- **抗干扰的协议。** REALITY、XHTTP、TLS 分片、ECH、uTLS 指纹、AmneziaWG 1.x/2.0 混淆，以及基于 QUIC 的
  MASQUE，每个节点都可以单独设置。
- **管理大量订阅。** 通过 URL、文件、二维码或粘贴链接导入；节点去重，单独停用某些服务器，用过滤规则改写节点，
  自动更新并限制请求频率。
- **省电。** 核心会挂起无法连通的隧道，而不是反复重试；订阅自动更新也有防止频繁请求的限制。

## 安装

1. 从 [Google Play](https://play.google.com/store/apps/details?id=com.leadaxe.lxbox)、
   [F-Droid](https://f-droid.org/zh_Hans/packages/com.leadaxe.lxbox/) 或
   [GitHub Releases](https://github.com/Leadaxe/LxBox/releases/latest) 安装。不需要 root。
2. 添加服务器：粘贴订阅链接，或者点**获取 WARP**。应用会注册 Cloudflare WARP 账号，并在设备上生成
   WireGuard 或 MASQUE 密钥，私钥不会离开手机。

## 功能一览

- **协议：** VLESS、VMess、Trojan、Shadowsocks、Hysteria2、TUIC v5、NaïveProxy、AnyTLS、SSH、SOCKS、HTTP、
  WireGuard / AmneziaWG、MASQUE（Cloudflare WARP）、TrustTunnel、OpenVPN、OpenConnect、Tailscale。
- **导入：** 订阅 URL、分享链接、WireGuard 与 AmneziaWG `.conf`、OpenVPN 配置文件（`.ovpn`）、Amnezia `vpn://` 链接、Xray JSON、
  sing-box JSON（单个 outbound 或整份配置）。
- **路由：** 按应用、域名、IP、端口、协议和 Wi-Fi 网络设置规则。规则指向“方向”，即一组命名的服务器；
  多个方向可以同时工作。
- **负载均衡：** 最快节点、轮询、保持到失效、按优先级切换。
- **DNS：** UDP、DoT、DoH 服务器，服务器组，独立的 DNS 规则。
- **诊断：** 实时连接、按应用记录的连接与 DNS 解析、节点诊断、内置测速。
- **运行模式：** VPN、本地 HTTP+SOCKS 代理，或两者同时启用。
- **自动化：** 快捷设置磁贴、Tasker 与 MacroDroid 的 Intent API、Debug API。
- **配置编辑器：** 直接查看和编辑 sing-box JSON。

每项功能的详细说明见[英文 README](README.md#features)，
使用条款见 [Purpose and terms of use](README.md#purpose-and-terms-of-use)。

## 许可证

L×Box 采用 [GNU General Public License v3.0](LICENSE) 许可证。
