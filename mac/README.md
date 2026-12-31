# e-acc macOS 版（未测试）

⚠️ **平台警告：开发者仅使用 Win64 平台验证，本 macOS 版本未经实测。**
如遇启动失败、权限提示或诊断异常，请在 GitHub Issues 反馈，或改用 Win64 版。

## 合规边界

- 仅对 `config/network.json` 中明确标记 `owned`（自有/已授权）或 `public`（公开只读）的域名做只读诊断。
- 只做 ICMP Ping、TCP 443 可达性、DNS 解析、traceroute、链路评分与采样留证。
- **不代理、不做 VPN、不转发流量、不修改 hosts/DNS/路由、不绕过学校或单位的网络访问限制。**

## 使用

- 双击 `e-acc.app` 打开图形界面；点顶部「PHANTALCON 幻鹰重构 ↗」可访问主站 `https://phantalcon.pages.dev/`。
- 命令行：

```sh
./e-acc.app/Contents/MacOS/e-acc --command checkup
./e-acc.app/Contents/MacOS/e-acc --command diag --count 3
./e-acc.app/Contents/MacOS/e-acc --command score --target ak.hypergryph.com --count 10
./e-acc.app/Contents/MacOS/e-acc --command recommend --count 6
./e-acc.app/Contents/MacOS/e-acc --command bundle
```

诊断包与连续监测样本写入 `~/Library/Application Support/e-acc/`，不含隧道私钥或账号凭据。

## 构建

由 GitHub Actions `build-installer.yml` 在 `macos-latest` 上用 PyInstaller（universal2）打包为 `e-acc-mac.zip` 并上传到 Release。
