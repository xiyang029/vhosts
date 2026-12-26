# vhosts 项目开发说明

## 项目概览

- Flutter 多平台工程，包名 `vhosts`。
- 自定义 hosts、DNS 和 VPN 数据面仅在 Android 实现；其他平台共享界面，不会建立 DNS VPN。
- Android 原生代码位于 `android/app/src/main/kotlin/com/xiyang/vhosts/`，使用 Kotlin。
- Dart 代码按 `app`、`core`、`features`、`shared` 分层，不要为小改动引入新的状态管理或网络库。

## 常用命令

```powershell
flutter pub get
flutter analyze
flutter test
flutter build apk --debug
```

修改 Android 原生代码后至少运行 `flutter analyze`、`flutter test` 和 `flutter build apk --debug`；修改 DNS 数据面需在 Android 设备或模拟器上做实际 DNS 查询验证。

原生 DNS/hosts 单元测试在 `android/` 下运行：

```powershell
.\gradlew.bat :app:testDebugUnitTest
```

## 核心链路

1. `lib/features/hosts`、`lib/features/dns` 提供编辑、启停和导入 UI；`lib/app/app_state.dart` 保存 `HostRule`、`DnsProfile`，经 `shared_preferences` 的 `SharedPreferencesAsync` 持久化（键 `state_json`）。
2. `AppState.toggleVpn()` 经 `lib/core/platform/dns_vpn_platform_service.dart` 的 `vhosts/dns` MethodChannel 传递 profile JSON 和 hosts JSON。
3. `MainActivity.kt` 接收调用、申请 `VpnService` 权限并启动 `DnsVpnService`；状态经 `vhosts/dns/events` EventChannel 回传 Flutter。
4. `DnsVpnService` 建立 TUN，仅添加本地 IPv4/IPv6 DNS 地址及 `/32`、`/128` 路由，读取 UDP/53 数据包并回写响应。
5. `DnsTransport.resolve()` 先按 hosts 规则匹配，命中且查询类型与目标 IP 家族一致时直接合成响应；否则按主、备顺序走 Plain UDP DNS（默认端口 53），带超时、重试和 LRU 缓存。
6. 提示信息通过 `fluttertoast` 调用 Android 原生 Toast；应用版本/ABI 使用 `package_info_plus`、`device_info_plus`，下载目录使用 `path_provider`，安装权限使用 `permission_handler`，安装 APK 使用 `open_filex`。

## hosts 规则

- 每条规则用 `matchType` 表示匹配方式：`exact`（精准）只匹配填写的完整域名；`suffix`（后缀）匹配该域名和所有子域名，例如 `example.com` 匹配 `example.com`、`a.example.com`。
- 域名统一填写 `example.com`，不使用 `*.` 前缀；读取旧数据里的 `*.example.com` 时会迁移为 `suffix` + `example.com`。
- 目标地址必须是数字 IPv4 或 IPv6；A 查询只接受 IPv4 目标，AAAA 查询只接受 IPv6 目标，不匹配时继续访问上游。
- 按列表顺序使用第一条命中的启用规则。

## DNS 与 IPv6 边界

- 默认四个 DNS 配置（阿里云 `223.5.5.5`、Cloudflare `1.1.1.1`、Google `8.8.8.8`、114 `114.114.114.114` 及其备用）均为传统 Plain DNS，不可编辑或删除；新增配置入口已移除，旧的自定义配置仍可编辑或删除。
- 仅支持传统 DNS 地址（IP、主机名或 `dns://` 前缀）；`https://`、`http://` 等 DoH 地址会被校验拒绝。
- 已实现 IPv6 DNS 入口 `fd00:7654:6e73::1/128`、IPv6 UDP/53 查询和 hosts AAAA 静态响应；仅当底层网络具备 IPv6 时 Android 才会使用该入口。
- 只路由两个本地 DNS 地址，不是完整 IPv6 VPN 或代理；IPv6 包按固定基础头解析并跳过常见扩展头，分片包、TCP DNS、DNS 分片和普通业务流量不在实现范围内。

## 修改注意

- Dart/Kotlin 的 JSON 字段名必须同步：`domain`、`matchType`、`targetIp`、`secondaryServer`、`timeoutMs`、`retryCount`。
- Plain UDP 上游 socket 必须调用 `VpnService.protect()` 防止回环；主机名形式的上游服务器通过底层非 VPN 网络解析，不得回落到 VPN 自身。
- 不要把 `addRoute()` 改成默认路由，除非同时实现完整 IP 转发。
- 新增 DNS 包逻辑时补充 DNS 报文、A/AAAA、hosts 优先级和 IPv4/IPv6 UDP 回包校验；现有测试不能替代设备验证。
- 不要回滚与当前任务无关的锁文件或平台生成文件变更。
- 功能修复或改动提交前必须升级 `pubspec.yaml` 的 `version`（格式 `x.y.z+build`，如 `1.0.13+14`）；`.github/workflows/release.yml` 仅在推送的 `pubspec.yaml` 版本号变化时触发 Release 构建，并把 `version` 中的 `x.y.z` 作为 GitHub Release 标签。