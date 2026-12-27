# HG5585F-CU 定制固件（PassWall / VNT 1.2.16 / EasyTier / ZeroTier / ttyd / Vantage）

基于 [`zxl8888888888/an7581-an7583`](https://github.com/zxl8888888888/an7581-an7583) 的 R16c 基线，为 **HG5585F-CU**（Airoha AN7581 + MT7916D WiFi）单独出一个固件，在正式版基础上恢复 **PassWall**、新增 **VNT 1.2.16**、**EasyTier**、**ZeroTier**、**ttyd 网页终端** 与 **Vantage 主题 / 实时仪表盘**。

原仓库完整说明见 [README-UPSTREAM.md](README-UPSTREAM.md)。

## 一句话结论

只构建一个机型 `hg5585f-cu`，改动集中在一个开关（`CU_CUSTOM=1`）、一份专用 seed 和一个专用工作流，不改正式版 5 机型的默认行为。

| 项 | 值 |
| --- | --- |
| 机型 | `hg5585f-cu` |
| Profile | `fiberhome_hg5585f-cu` |
| 子目标 | `airoha/an7581` |
| 工作流 | `.github/workflows/build-hg5585f-cu.yml` |
| 配置种子 | `extra/seed-cu.config` |
| WiFi | MT7916D（`kmod-mt7915e` / `mt7916-firmware` / `airoha-en7581-mt7916-npu-firmware` / `wpad-openssl`） |
| 固件命名 | `arioha-hg5585f-cu-R<REVISION>-B26-<月>-<日>.itb` |
| 网口布局 | `lan1-3` = LAN，`lan4` = 第二 WAN（`wan2`），`pon0` = 第一 WAN（`wan`） |
| WiFi EEPROM | 公版 `wifi/mt7916_eeprom.bin` 已编入 `/lib/firmware/mediatek/` |
| 出厂主题 | **Vantage**（`luci-theme-vantage` 1.4.0，深色/浅色/自动；MYOS-NEW、Argon 保留可切） |

## 本次更新（2026-12-27 17:20）：修复 onu feed 的 Rust 离线编译（仅代码）

run **`52079838184`** 编译 58 分钟后失败，日志里**唯一**的致命错误是
`package/feeds/onu/airoha-pon-daemons/compile Error 101`：
`cargo install ... --offline --locked` 报 `error: no matching package named
cmac` found，并明确提示 `retry without --offline`。该包 `Build/Prepare` 只复制
`Cargo.toml` / `Cargo.lock` / `src`，没有 `vendor/` 与 `.cargo/config.toml`，
而主树 `include/rust-package.mk` 仍强制离线。

同轮 **Rust 工具链（rustc 1.99.1 / cargo）、`shadowsocks-rust`、`airoha-ponctl`
全部编译成功**，说明前几轮修复已生效，只差这一个包。照 2.4c 的手法在
`feeds/onu/airoha-pon-daemons/Makefile` 的 include 之后覆盖
`CARGO_PKG_ARGS = --locked`（去掉 `--offline`、保留 `--locked`），不改全局机制、
不影响离线模式本就能编的 `airoha-ponctl`。由
[`tests/test_rust_offline_packages.py`](tests/test_rust_offline_packages.py) 与
[`tests/test_passwall_rust_fallback.py`](tests/test_passwall_rust_fallback.py) 共同守住。

## 本次更新（2026-12-27 16:15）：主源码 clone 加重试，抗 runner 网络抖动

run **`52078167074`** 在 step 9 第一步就失败：runner 到 `github.com:443`
连接超时 133 秒，`fatal: Couldn't connect to server`。这是 GitHub Actions
runner 的偶发网络故障，**与仓库代码无关**——瘦身、新无线、v2ray-plugin 守卫、
Rust 工具链修复都还没执行到。`scripts/prepare.sh` 的主源码 clone 改为
`cu_git_clone_retry`（3 次重试、失败先清半成品目录、显式 `::error::` 退出），
由 [`tests/test_clone_retry.py`](tests/test_clone_retry.py) 守住。

## 本次更新（2026-12-27 13:40）：体积控制，把固件压回 fit 卷内（仅代码）

**结论**：`12-22` / `12-23` 两版固件刷不进去的根因是**镜像超过分区**。设备 UBI 里
`fit` 卷只有 **97.1 MiB**（802 LEB，且 `avail_eraseblocks=0`），而两版 FIT 的
`data-size` 分别已达 119.3 / 127.2 MiB；官方 `nand_upgrade_prepare_ubi` 的自动
删卷重建在该机型 ramfs 阶段没生效，于是每次都「重启回旧固件」。本轮通过**裁重复
组件 + 提高压缩比**把体积压回容量内，不依赖那条不可靠的重建流程。

**体积曲线**（`data-size` 才是判据，不是 `.itb` 总大小）：

| 版本 | `.itb` | `data-size` | 97.1 MiB 卷 | 实测 |
| --- | --- | --- | --- | --- |
| 12-19 14:20 | 95.2 MiB | ~89.9 | ✅ | 刷成功过 |
| 12-20 03:53 | 97.4 MiB | ~92.1 | ✅ | 设备现跑的旧版 |
| 12-22 09:51 | 124.6 MiB | **119.3** | ❌ | 刷不进 |
| 12-22 16:59 | 132.5 MiB | **127.2** | ❌ | 刷不进 |

**改动（三处配置一致 + 压缩开关 + 测试）**：
- 移除 **OpenClash 整套**：`luci-app-openclash`（7.95 MiB 压缩后）与
  `prepare.sh` 注入的 Mihomo 内核 `/etc/openclash/core/clash_meta`（54.8 MiB 未压缩、
  约 19 MiB 压缩后），合计约 **27 MiB**。该组件非本定制版要求，代理能力由 PassWall 覆盖；
  注入逻辑保留但由 `INCLUDE_OPENCLASH=1` 显式开启，默认关闭并带一致性校验。
- 移除 **AdGuard Home** 双包（11.15 MiB 压缩后）：与已保留的 `smartdns` / `mosdns`
  同为占 53 端口的 DNS 组件，本来同一时间只能启用一个，属重复能力。
  注意 **12-22 解除的「不集成」反向断言并未恢复**，只是取消正向选中。
- `scripts/prepare.sh` 把 `CONFIG_TARGET_SQUASHFS_BLOCK_SIZE` 从上游默认 256 KiB
  提到 **1024 KiB**（上游 `config/Config-images.in` 允许的最大值），并在
  `make defconfig` 后校验读回值，防止被重置；预计再省 3~8%。
- `EXTRA_REQUIRED_PKGS`、末尾通用关键包校验循环、`tests/test_cu_extras.py`
  同步调整；新增 [`tests/test_slim_image.py`](tests/test_slim_image.py) 守住
  「裁掉了什么」与「不能误删什么」。

**预期**：`data-size` 由 127.2 MiB 降到约 **85~91 MiB**（裁约 36 MiB + 压缩增益），
低于 97.1 MiB 卷并留有余量；`tailscale` + `luci-app-tailscale`、PassWall、
VNT / EasyTier / ZeroTier / WireGuard、Lucky、VirtualHere 等用户明确要求的组件**全部保留**。

> **本次只更新仓库信息，未生成新固件**：提交带 `[skip ci]`。要出瘦身版固件需另行触发编译。
> 后续 2026-12-27 14:50 补裁 `v2ray-plugin` 时，已按用户要求立即触发全量编译（见下节）。

### 同批附带（2026-12-27 14:20）：出厂无线默认值

CU 定制版出厂无线由首启脚本 **`/etc/uci-defaults/99-wifi`** 生成（`scripts/prepare.sh` 3.3 段注入），
原默认是机型名 `HG5585F-CU` + 密码 `88888888`（`psk2`，2.4G/5G 两个 radio 同名）。
按用户要求，仅 `hg5585f-cu` 改为 **SSID `Hg100`**、**密码 `1%2-3+4×5`**；
其余机型保持「机型名大写 + 八个 8」，不影响正式版 5 机型。

密码含 `%`、`+` 与 **U+00D7 乘号 `×`**（不是字母 x，UTF-8 两字节 `c3 97`），
9 个码点 / 10 字节，符合 WPA2 PSK 长度要求。为避免 sed 替换串或 shell 把
这些字符误解释，注入改用 Python 字面替换 `__SSID__` / `__WIFI_KEY__` 占位符，
落地后用 `grep -qF` 校验；运行时 `uci -q set "wireless.$s.key=$WIFI_KEY"` 在双引号内
按字面量展开。由 `tests/test_wifi_defaults.py` 守住。

> 两点注意：① 该密码会**明文出现在公开仓库的 `scripts/prepare.sh` 里**（原来八个 8 也是明文），
> 刷过此固件的设备请自行评估暴露风险；② 客户端输入 `×` 时容易误输成 `x` / `*`，
> 连不上时先核对输入法给出的确实是 U+00D7。

### 补裁（2026-12-27 14:50）：PassWall 的 v2ray-plugin + 立即触发编译

**结论**：离线精算显示瘦身 + 新无线后的 `.itb` 约 99~102 MiB，相对
`nand_upgrade_fit` 重建 `fit` 卷时的 `101834752 B`（97.12 MiB）参考线仍超
1.9~4.7 MiB；选一个「用户没点名要、又足够大」的默认附属组件补裁，
给余量留保险，然后按用户要求立即重跑全量编译。

- 选中 **`v2ray-plugin`**：16.21 MiB 未压缩 / **4.64 MiB 压缩后**，
  由 `luci-app-passwall` 的 `INCLUDE_V2ray_Plugin`（`aarch64` 下 `default y`）
  自动 `select` 出来，只是 Shadowsocks 的 v2ray 插件，不在用户组件清单里。
- 关闭方式：`extra/seed-cu.config` 追加 `# CONFIG_PACKAGE_luci-app-passwall_INCLUDE_V2ray_Plugin is not set`；
  `scripts/prepare.sh` 在 `make defconfig` 后校验读回值，被重置就直接失败；
  `tests/test_slim_image.py` 增加 2 项断言守住；README 体积控制章节同步。
- **不碰** `INCLUDE_Xray` / `INCLUDE_SingBox` / `geoview` / `haproxy`，
  也不动用户明确要求的 EasyTier、sing-box、Lucky、xray-core、Tailscale 等。
- 恢复方式：删掉 seed 里那行 `is not set` 即可（PassWall 的 default y 会重新带出）。

本轮为**代码 + 立即触发编译**：提交带 `[skip ci]` 避免 push 自动编译，
改由 `workflow_dispatch` 手动触发唯一一次全量编译，出厂同时带上瘦身版与
SSID `Hg100` / 密码 `1%2-3+4×5` 的新无线默认值。

### 编译 run `52071354659` 失败后的第三次 Rust 修复（2026-12-27 15:40）

该 run 的回归测试与 `prepare.sh` 都通过（说明瘦身、新无线、v2ray-plugin
守卫、2.4c 的 `CARGO_PKG_ARGS` 覆盖均已生效），在 step 10「下载并编译」
跑了约 45 分钟后失败于：

```
.../staging_dir/target-aarch64_cortex-a53_musl/host/bin/cargo: No such file or directory
make[3]: *** [Makefile:64: .../shadowsocks-rust-1.25.0/.built] Error 127
```

根因链：`immortalwrt/packages` 删除 `lang/rust/` 后，packages feed 不再有
`rust/host`；主树 `tools/Makefile` 只在 `CONFIG_USE_RUST_TOOLCHAIN=y` 时才把
`tools/rust` 加入工具列表，而该符号由 `toolchain/Config.in` 的
`default y if USE_RUST_BUILD || USE_RUST_PREBUILT || USE_RUST_HOST` 推出，
`USE_RUST_PREBUILT` 又只在 `EXPERIMENTAL` 下默认 y。本机 `.config` 没开
`EXPERIMENTAL`，于是 choice 落到 `RUST_TOOLCHAIN_NONE`（说明里写「用 packages
feed 的 rust/host」），而 feed 已无此包 → cargo 从未被构建。

修复（`scripts/prepare.sh` 的 `.config` 生成块 + defconfig 后校验）：
显式写入 `CONFIG_USE_RUST_PREBUILT=y` 与 `CONFIG_USE_RUST_TOOLCHAIN=y`，
由 `tools/rust` 下载 rustc / cargo / rust-src / llvm-tools 预编译包，
`libstd-rust` 从源码构建目标架构 rust-std；同时显式关闭
`KERNEL_RUST` / `BUILD_BINDGEN` / `USE_CBINDGEN` / `USE_CORROSION` /
`RUST_PREFER_DYNAMIC` 这些 `depends on USE_RUST_TOOLCHAIN && default y`
的连带项，避免额外编译 LLVM BPF、bindgen、cbindgen、corrosion。
由 `tests/test_rust_toolchain.py` 守住。

**追加修正（run `52077037076`）**：第一次设这几个符号时把它们写进 `make defconfig`
的种子，结果 `conf --defconfig=.config Config.in` 按 Kconfig 的 depends/default
重新求值后把 `USE_RUST_*` 全清成隐藏 n（`.config` 里连 `is not set` 都不出现），
`prepare.sh` 的读回校验在 6 分钟内直接失败。现改为：种子里同时写 choice 符号
`CONFIG_RUST_TOOLCHAINOPTS` / `CONFIG_RUST_TOOLCHAIN_PREBUILT`，并在
**defconfig 之后**统一「先删旧值、再强制追加」到 `.config`。因为
`include/toplevel.mk` 是 `-include .config`，`tools/Makefile` 与
`include/rust-values.mk` 读的是 make 变量，而 make 的 config-check 对
out-of-sync 只警告、不改 `.config`，所以注入值在整轮构建中稳定保留。

## 本次更新（2026-12-22 22:20）：补上 luci-app-tailscale 图形界面（仅代码）

**结论**：`luci-app-tailscale` 已接入，但**不是**往 `feeds.conf` 里写一条 `src-git`。
第三方 [`asvow/luci-app-tailscale`](https://github.com/asvow/luci-app-tailscale) 的仓库
**根目录就是包目录**（Makefile 在根），不是标准 feed 结构；硬加 `src-git` 会让
`feeds update` 的 `include/scan.mk` 按 feed 名把它扫成一个同名包，与
`immortalwrt/packages` 的 `net/tailscale` 撞名，且 `feeds install -a` 只认
`<feed>/<pkg>/Makefile`。所以按上游 README 的官方构建说明，把 v1.2.6 固定版本
clone 进 `package/luci-app-tailscale`（与 VNT/EasyTier 同一注入方式），效果等同于「加 feed」，
又不污染 `feeds.conf` 和 `DEAD_FEEDS` 死链清单。

| 项 | 值 |
| --- | --- |
| 包 | `luci-app-tailscale` **v1.2.6**（pin 到 `534eb3f`，luci2 / JS 界面，GPL-3.0-only） |
| 依赖 | `+tailscale`（主包已在 seed 中选中）、`include $(TOPDIR)/feeds/luci/luci.mk` |
| 冲突处理 | 上游要求先删 `net/tailscale/Makefile` 里自带的 `/etc/init.d/tailscale`、`/etc/config/tailscale` 安装项（含 conffiles 共 3 行），改由 luci-app 的 `root/` 提供；脚本精确校验 3 行后才动手，数量不符直接失败，不盲目 patch |
| 改动 | `prepare.sh` 新增 2.2 段注入与冲突让位；`extra/seed-cu.config` 加 `CONFIG_PACKAGE_luci-app-tailscale=y`；工作流 `EXTRA_REQUIRED_PKGS` 加校验；`tests/test_tailscale.py` 扩到 7 项断言；两份 README 同步 |

刷机后 LuCI 菜单在 **服务 → Tailscale**（也可继续用 `tailscale up` 命令行）。
**注意**：当前正在跑的编译 run `51079059327` checkout 的是 `19d8e10`，**不含本次改动**；
按约定没有取消它、也没有自动触发新编译，需要带界面的固件时另行提出再跑一次。

## 本次更新（2026-12-22 21:55）：恢复集成 Tailscale，并立即重新编译

**结论**：Tailscale 从建库首个 commit（`9525c2a`）起就在「按需求移除（不回滚）」清单里，
`prepare.sh` 还有一条反向断言：一旦 `.config` 出现 `CONFIG_PACKAGE_tailscale=y`
或 `luci-app-tailscale=y` 就 `exit 1`。所以此前所有固件（含刚出的 12-22 版）都不含它，
**不是漏编**。本次按新指令解除断言、加入主包，并立即触发一次全量编译。

| 项 | 值 |
| --- | --- |
| 包 | `tailscale` **1.106.4**（Go 编译，BSD-3-Clause） |
| 来源 | `immortalwrt/packages` feed 的 `net/tailscale`，**无需新增 feed** |
| 依赖 | `+ca-bundle +kmod-tun`（固件本就具备） |
| LuCI | 官方 `immortalwrt/luci` **无** `luci-app-tailscale`，只装本体，用 `tailscale up` 配置 |
| 改动 | `prepare.sh` 解除反向断言；`extra/seed-cu.config` 加 `CONFIG_PACKAGE_tailscale=y`；工作流 `EXTRA_REQUIRED_PKGS` 加 `tailscale`；`README-UPSTREAM.md` 同步；`tests/test_tailscale.py` 5 项断言 |

刷机后启用：`tailscale up`（按需加 `--advertise-routes=` 等），登录账号后到 Tailscale 管理页授权。
与 VNT / EasyTier / ZeroTier / WireGuard 四套组网并存，注意别让路由与网段互相打架。
LuCI 图形菜单已按后续指令接入（见上一节），不再需要另行提出。

## 本次更新（2026-12-22 13:20）：修复首版编译失败（PassWall feed Rust 机制回退，仅代码）

带 VirtualHere 的首版编译 run `50927553991` 在「下载并编译」步骤失败，唯一致命错误：

```
error: no matching package named `aes` found
make[3]: *** [.../shadowsocks-rust-1.25.0/.built] Error 101
ERROR: package/feeds/passwall_packages/shadowsocks-rust failed to build.
→ package_compile Error 2 → world Error 2
```

**根因**：`Openwrt-Passwall/openwrt-passwall-packages` 的 `c64fa3fe`（"Ensure compatibility with upstream Rust settings", 2026-12-21）把 `shadowsocks-rust` 从 immortalwrt 的 `feeds/packages/lang/rust/rust-package.mk`（cargo 在线拉 crates，`CARGO_HOME=dl/cargo`）切到本固件（OpenWrt main）自带的 `include/rust-package.mk` —— 后者强制 `--offline`，要求源码自带 `vendor/` + `.cargo/config.toml`（vendor tarball 由 `DownloadMethod/cargo-vendor-*` 现场生成）。但该包 Makefile 仍用上游 codeload 源码 tarball（不含 `vendor/`），离线模式下自然找不到 `aes` crate。对照 12-19 成功编译日志：那次命令无 `--offline`、`CARGO_HOME=dl/cargo`，正是旧机制。

**修复演进**（`scripts/prepare.sh` 2.4c，仅 `CU_CUSTOM=1`）：
- **12-22 首版**：把该包 include 回退到 immortalwrt 旧 `rust-package.mk` 并顶层补 `PKG_BUILD_DEPENDS+=rust/host`（run `50978665736` 成功）。
- **12-27 现行**：`immortalwrt/packages` 上游 `3a9f8b5d42`「rust: remove the Rust toolchain」/ `ea985e8066`「Merge Official Source」删除了整个 `lang/rust/` 目录（7 个文件），旧文件校验在 run `52068862360` 的 prepare 阶段直接失败。改为**不动 include 路径**，只在该包 Makefile 的 include 之后覆盖 `CARGO_PKG_ARGS = --locked`（去掉主树的 `--offline`，保留 `--locked`）——主树 mk 用 `=` 递归展开且只在 cargo recipe 中求值，故包内后赋值生效，让 cargo 在线拉 crates，与 12-19/12-22 成功版一致。
- **不动 feed 版本**（sing-box 等更新照常保留）、不影响其他 Rust 包、不引入闭源 vendor 二进制；幂等（已修复或上游自修则跳过），带主树前置校验与 2 项落地校验。
- `bash -n` 通过；`tests/test_passwall_rust_fallback.py` 8 项断言；回归测试 81 项全过。

## 本次更新（2026-12-22 07:50）：按清单盘点并补齐 4 组插件（仅代码，未生成新固件）

用户给出 12 项清单要求「原来有就有没有增加下」，逐项核对 seed、工作流关键包校验与最新固件 `apk installed` 385 包：

| 清单项 | 原来 | 处理 |
| --- | --- | --- |
| ZeroTier | ✅ 有 | 不动 |
| smartdns | ✅ 有（含 LuCI + 中文包） | 不动 |
| p910nd（打印服务器） | ✅ 有（含 LuCI + 中文包） | 不动 |
| 终端 ttyd | ✅ 有（含 LuCI + 中文包） | 不动 |
| PassWall | ✅ 有 | 不动 |
| VNT 1.2.16 | ✅ 有 | 不动 |
| EasyTier | ✅ 有 | 不动 |
| VirtualHere | ✅ 刚加 `vhusbd-online`（在线版） | 不动，正在编译 |
| OFA 行为管理（appfilter/oaf） | ✅ 有（含 `kmod-oaf`、`oaf-feature`） | 不动 |
| **wireguard** | ❌ 无 | **补** `wireguard-tools` + `kmod-wireguard` + `luci-proto-wireguard` |
| **mosdns / smartdns** | smartdns ✅ / mosdns ❌ | **补** `mosdns` 5.3.3 |
| **lucky** | ❌ 无 | **补** `lucky` 3.5.0 + `luci-app-lucky`，引入 `gdy666/luci-app-lucky.git;main` feed |
| **AdGuard Home** | ❌ 无（且被反向断言禁止） | **补** `adguardhome` + `luci-app-adguardhome`，**解除原「不集成」断言** |

**改动四处一致 + 两处配套**：`extra/seed-cu.config` 8 行、工作流 `EXTRA_REQUIRED_PKGS` 8 项、`scripts/prepare.sh`（CU 分支追加 Lucky feed、`DEAD_FEEDS` 加 `lucky` 使其 `CONFIG_FEED_*=m` 避免 `apk update` 404、解除 AdGuard Home 反向断言）、[`tests/test_cu_extras.py`](tests/test_cu_extras.py) 6 项断言；`tests/test_model_config.py` 的 DEAD_FEEDS 断言同步加 `lucky`。

> **两处需要注意**：① AdGuard Home 是你之前明确要求「不集成」、被 `prepare.sh` 反向断言挡住的，本次按新指令恢复，等于**推翻旧约定**；② `smartdns` / `mosdns` / `adguardhome` 都占 53 端口，编进固件后开机默认都不自启，**同一时间只启用一个**，否则 DNS 冲突。Lucky 与 VirtualHere 一样是编译期从上游 releases 下架构二进制，仓库不内嵌。

> **本次只更新仓库信息，未生成新固件**：提交带 `[skip ci]`，不会触发新编译，也不影响正在跑的 VirtualHere 编译 run。要一次编进全部需重新触发。

## 本次更新（2026-12-21 18:10）：加入 VirtualHere USB Server（仅代码，未生成新固件）

把 **VirtualHere（USB over IP 服务端）** 以「在线版」形式编进 CU 固件：自建 GPL 包 [`package/vhusbd-online/`](package/vhusbd-online/)（`Makefile` + `vhusbd.init` + `vhusbd.config` + 在线下载器），由 `scripts/prepare.sh` 2.4b 段在 `CU_CUSTOM` 下拷入构建树。

| 项 | 值 |
| --- | --- |
| 包 | `vhusbd-online`（`PKGARCH:=all`，GPL-2.0-only，源自 `x-wrt/com.x-wrt`，按 APK 固件适配） |
| 出厂状态 | **默认禁用** `vhusbd.config.enabled=0` —— 不下载、不监听 7575、不预置防火墙放行 |
| 二进制来源 | 首次启用时 `/usr/bin/vhusbd-online` 从 `virtualhere.com` 下载 `vhusbdarm64`（实测 446312 B / HTTP 200）到 `/usr/bin/vhusbd`（overlay 持久） |
| 接入四处 | `extra/seed-cu.config` 1 行、工作流 `EXTRA_REQUIRED_PKGS`、`scripts/prepare.sh` 2.4b、[`tests/test_vhusbd_online.py`](tests/test_vhusbd_online.py) 7 项断言 |

**为什么不放二进制**：VirtualHere 服务端 `vhusbd` 是闭源商业软件，官方对 GitHub 上的 `luci-app-virtualhere` 发起过覆盖 **342 个仓库网络**的 DMCA 下架（`github/dmca` 2023–2025 多次记录）。仓库与固件只放 GPL 脚本/配置，把下载留到设备首次启用时，规避版权风险，也不用往固件里塞 446 KB 闭源 blob。

> **本次只更新仓库信息，未生成新固件**：提交带 `[skip ci]`，不会触发编译；要出带 VirtualHere 的新固件，按惯例另行提出。

**启用方法（刷机后在设备上执行）**：
```sh
uci set vhusbd.config.enabled='1'; uci commit vhusbd; /etc/init.d/vhusbd restart
logread | grep vhusbd-online          # 看到 download vhusbd success 即就绪
```
服务端默认 TCP **7575**（客户端发现用 UDP 7575）。出厂防火墙保持默认 `REJECT`，**不自动开端口**；局域网使用按需放行，**务必限定端口与来源，不要写 `proto all` 的无条件 ACCEPT**（另一台 LibWrt 机器上就因 `firewall.virtualhere` 写成无条件放行，把 WAN input 整体放开过）。需要密码保护可在 `/etc/vhusbd.conf` 加 `ServerPassword=...`。免费版同一服务器同时只允许连接 1 个 USB 设备。

## 本次更新（2026-12-20 06:26）：修复自建 feed 在线死链（仅代码，未生成新固件）

现场 30 段路由器跑 `apk update` 时，6 个 `downloads.immortalwrt.org` 源报 `wget: exited with error 8` + `6 unavailable`（rc=6）。实测这 6 个 URL 一律 **404**，正常的 6 个源与 Vantage 签名仓库均 200；官方 `snapshots/packages/aarch64_cortex-a53/` 目录索引与 `feeds.conf` 都只有 `base` / `luci` / `packages` / `routing` / `telephony` 五个 feed，所以是**永久性死链，不是网络或证书问题**。

根因在构建期：`include/feeds.mk` 的 `FeedSourcesAppendAPK` 按 `feeds.conf` 给每个 feed 生成一行 `%U/packages/%A/<feed>/packages.adb` 写进 `/etc/apk/repositories.d/distfeeds.list`，而本库 `feeds.conf` 里的自建 feed 并没有在官方下载站发布在线仓库。

| 项 | 实现 |
| --- | --- |
| 官方内建机制 | `scripts/feeds` 的 `feed_config` 把 `CONFIG_FEED_<name>` 定义为 **tristate**，帮助文本明确写 "Say M to add the feed commented out."；`=m` 时 `FeedSourcesAppendAPK` 给该行加 `# ` 前缀 |
| 修复 | `scripts/prepare.sh` **6.1**：`make defconfig` 后把 `onu` / `passwall_luci` / `passwall_packages` / `pon_drivers` / `qmodem` / `video` / `vantage` 共 7 个 `CONFIG_FEED_*` 置 `m`，带断言；只影响生成的仓库行是否注释，不影响 feed 包参与编译（`feeds.mk` 中该符号仅被 `FeedSourcesAppend*` 使用） |
| 为什么是 7 个 | 现场固件是 6 个死链；`ee0ce53` 加入的 `vantage` feed 会让**下次编译**的固件再多一条 `vantage` 死链（其在线仓库走 `customfeeds.list` 的签名仓库，不走官方站），一并纳入 |
| 真机侧 | 已在 30 段路由器注释 6 行并留 `distfeeds.list.bak`：`apk update` rc=0、`OK: 10351 distinct packages available`，`apk upgrade --simulate` 不再需要 `--force-missing-repositories` |
| 校验 | `bash -n` 通过；回归测试 42 项全过（新增 1 项）；离线复现 `FeedSourcesAppendAPK`：13 行中官方 6 行有效、7 行被注释 |

本次仅更新代码，提交带 `[skip ci]`，**不触发新编译、不生成新固件**。

## 本次更新（2026-12-20 06:15）：Vantage 主题 + 仪表盘编进固件，重新编译

把 **Vantage 1.4.0**（`anothaDev/luci-theme-vantage`）作为 OpenWrt feed 编进固件，与现场 30 段路由器上已装的版本一致。

| 项 | 实现 |
| --- | --- |
| feed | `scripts/prepare.sh` 的 `CU_CUSTOM` 分支追加 `src-git vantage https://github.com/anothaDev/luci-theme-vantage.git;v1.4.0`（官方支持 `;<tag>` 固定发行版），带写入校验；无同名包冲突，追加末尾 |
| seed | `extra/seed-cu.config` 补 4 行：`luci-theme-vantage`、`luci-app-vantage`、`luci-i18n-vantage-theme-zh-cn`、`luci-i18n-vantage-zh-cn` |
| 校验 | 工作流 `EXTRA_REQUIRED_PKGS` 加入上述 4 包，参与 defconfig 后的「关键包校验」，被静默丢弃即构建失败 |
| 出厂主题 | `scripts/prepare.sh` **3.0.1b**：静态 `/etc/config/luci` 直接写成终态 —— `mediaurlbase '/luci-static/vantage'` + `themes` 段注册 `option Vantage`；官方 `30_luci-theme-vantage` 因条目已存在（`new=0`）不会抢占，规避官方 INSTALL.md 警告的 uci-defaults 字母序抢占问题 |

依赖 `luci-base` / `rpcd` / `rpcd-mod-iwinfo` / `rpcd-mod-ucode` / `ucode-mod-{uci,ubus,fs,rtnl,nl80211}` 均在现机已装、由现有 feeds 提供，无需额外注入。两个包均 **noarch**。中文包命名注意：主题 Makefile 设 `LUCI_BASENAME:=vantage-theme` → `luci-i18n-vantage-theme-zh-cn`，仪表盘为默认名 `luci-i18n-vantage-zh-cn`。

本次由 `scripts/**` / `extra/**` / 工作流自身命中 `push.paths` **自动触发全量编译**（不带 `[skip ci]`）。核对点：编译日志关键包校验含 4 个 vantage 包、`BUILD-INFO.txt`、Release 的 `.itb`；刷机后登录页即 Vantage 深色主题，落地页为实时仪表盘。

## 本次更新（2026-12-19 22:37）：双 WAN + WiFi 公版 + ttyd 一起进固件，重新编译

把 `wifi/mt7916_eeprom.bin`（公版 A，sha256 `2d390674…`）通过 OpenWrt `files/` overlay 编入 `/lib/firmware/mediatek/mt7916_eeprom.bin`，实现在 `scripts/prepare.sh` 的 3.0.3c：来源校验（4096 B / magic `0x7916` / SHA256）→ `install -m 0644` → overlay 内二次 SHA256 校验，任一步失败即中断构建。详见 [wifi/README.md](wifi/README.md)。

同批还加入 **ttyd 网页终端**：`extra/seed-cu.config` 末尾补 `ttyd` / `luci-app-ttyd` / `luci-i18n-ttyd-zh-cn` 三行，并在工作流 `EXTRA_REQUIRED_PKGS` 加 `ttyd luci-app-ttyd` 参与关键包校验。包由现有 `immortalwrt/packages` + `immortalwrt/luci` feed 提供，无需注入新 feed。

本次编译范围：**PassWall / VNT 1.2.16 / EasyTier / ZeroTier / ttyd + 双 WAN（lan4=wan2）+ WiFi EEPROM 公版** 全部进固件。做法：先取消上一轮不带公版的 run `50499307654`，再推送代码，由 `scripts/**` / `extra/**` / 工作流自身命中 `push.paths` 自动触发全量编译。

核对点（编译日志/产物）：`CU 双 WAN：LAN=lan1 lan2 lan3 / wan=pon0 / wan2=lan4(dhcp,metric 20)`、`WiFi EEPROM 公版已注入 … (4096 B, sha256 2d390674714f…)`、关键包校验含 ttyd、`BUILD-INFO.txt` 与 Release 里的 `.itb`。

## 本次更新（2026-12-19 22:15）：LAN4 改为第二 WAN（双 WAN，仅代码，未生成新固件）

把面板第 4 个电口改成 WAN，且**保留光口 `pon0` 作为第一 WAN**（双 WAN）。实现位于 `scripts/prepare.sh` 的 3.0.3b：

| 项 | 出厂默认 |
| --- | --- |
| LAN 桥 | `br-lan` = `lan1 lan2 lan3`（192.168.2.1） |
| 第一 WAN | `wan` = `pon0`（DHCP），保持主默认路由 |
| 第二 WAN | `wan2` = `lan4`（DHCP，`metric 20`），自动带出 `wan26`（DHCPv6） |
| 防火墙 | wan zone 增加 `wan2` / `wan26`（masq / mtu_fix 生效） |
| 面板灯 | `blue:lan-4` 仍绑 netdev `lan4`，照常亮，变为第二 WAN 链路灯 |

做法：精确 patch 上游 `board.d/02_network` 的 `fiberhome,hg5585f-cu` case 块（标准与 usb-sfp 两个分支各注入一次 `ucidef_set_interface "wan2" …`），由 `config_generate` 遍历 board.json 生成 `/etc/config/network`，属"出厂即终态"；同时给静态 `etc/config/firewall` 的 wan zone 追加两行。`metric 20` 避免两条同 metric 默认路由冲突。**不改 DTS / 01_leds / 其它机型接口行**，patch 带注入计数与"CT 分支未被误改"断言。

> 本次提交带 `[skip ci]`，只更新 GitHub 代码、**不触发编译、不生成新固件**。要让双 WAN 真正生效，需在 Actions 手动 Run workflow 全量编译一次。

## 本次更新（2026-12-19 21:30）：CU 版加入 ZeroTier（仅代码，未生成新固件）

在 `extra/seed-cu.config` 加入 `zerotier`、`luci-app-zerotier`、`luci-i18n-zerotier-zh-cn` 三行（与 `extra/seed-personal.config` 同源），并在 `build-hg5585f-cu.yml` 的 `EXTRA_REQUIRED_PKGS` 加入 `zerotier` 参与关键包校验。zerotier 由现有 `immortalwrt/packages` 与 `immortalwrt/luci` feed 提供，**无需改 `scripts/prepare.sh` 或注入新 feed**。

> **本次只更新代码，没有生成新固件**：提交信息带 `[skip ci]`，GitHub Actions 会跳过 push 触发的工作流；且 `concurrency` 配置未改动。当前正在进行的构建 [run 50479254219](https://github.com/sunulin/HG5585F-CU/actions/runs/50479254219) 基于旧 commit `9525c2a`，**产出的固件不含 zerotier**。要让 zerotier 真正进固件，需之后在 Actions 手动 **Run workflow**（会重新全量编译）。

配置不进固件：不固化任何 ZT 节点身份/示例网络，刷机后以全新节点 `zerotier-cli join d3ecf5726dff42b2` 并在 ZT Central 授权一次。

## 本次更新（2026-12-19）：WiFi EEPROM 公版

新增 [`wifi/`](wifi/) 目录：基于用户提供的 **5 份逐台 MT7916 WiFi 校准数据**生成**公版** `wifi/mt7916_eeprom.bin`（sha256 `2d390674…`），用于修补刷机后无线缺失的问题，附生成脚本、差异报告与来源校验清单。

> **本次只更新仓库信息，未生成新固件**：新增文件在 `wifi/**` 与 `README.md`，不在 `build-hg5585f-cu.yml` 的 `push.paths` 监听范围内，因此这次 push **不会触发编译**。把公版编进 rootfs 需要改 `scripts/prepare.sh`（会命中 `scripts/**` 触发构建），该步骤后续已于 22:37 完成并随全量编译接入，详见 [wifi/README.md](wifi/README.md)。

| 项 | 值 |
| --- | --- |
| 来源 | 5 台同平台（AN7581/EN7581）`mtd13-factory.bin` → JFFS2 → `AX3000_RT30xxEEPROM_5.bin` 前 4096 B |
| 台间一致性 | 4032 / 4096 字节完全一致，仅 64 字节有差异（16 个区间） |
| 生成规则 | 取最典型样本（medoid `D069FF3F1850`）+ 13 个设备唯一字段清零 |
| 主产物 | `wifi/mt7916_eeprom.bin`（4096 B，magic `0x7916`） |
| 对照产物 | `wifi/mt7916_eeprom_consensus.bin`（逐字节中位数共识版） |
| 用途 | 作为 `/lib/firmware/mediatek/mt7916_eeprom.bin` 编进固件，或直接写入已刷机机器 |

## 新增的十一组插件

| 插件 | 版本 / 来源 | 包 |
| --- | --- | --- |
| PassWall | `Openwrt-Passwall/openwrt-passwall` + `openwrt-passwall-packages`（main，`luci-app-passwall` 26.12.13） | `luci-app-passwall`、`xray-core`、`sing-box`、`chinadns-ng`、`dns2socks`、`microsocks`、`tcping`、`geoview`、`dnsmasq-full` |
| VNT | `lmq8267/luci-app-vnt` **tag 1.2.16**（`vnt` 客户端 1.2.16） | `luci-app-vnt`、`vnt`、`kmod-tun` |
| EasyTier | `EasyTier/luci-app-easytier`（`version.mk` = 2.7.0） | `luci-app-easytier`、`easytier`、`kmod-tun` |
| ZeroTier | `immortalwrt/packages` + `immortalwrt/luci` feed（官方包，1.14.x） | `zerotier`、`luci-app-zerotier`、`luci-i18n-zerotier-zh-cn` |
| ttyd 网页终端 | `immortalwrt/packages`（`utils/ttyd`）+ `immortalwrt/luci`（`applications/luci-app-ttyd`），`LUCI_DEPENDS` 带 `+ttyd` | `ttyd`、`luci-app-ttyd`、`luci-i18n-ttyd-zh-cn` |
| Vantage 主题 / 仪表盘 | `anothaDev/luci-theme-vantage.git;v1.4.0`（**tag v1.4.0**，官方 OpenWrt feed，noarch） | `luci-theme-vantage`、`luci-app-vantage`、`luci-i18n-vantage-theme-zh-cn`、`luci-i18n-vantage-zh-cn` |
| VirtualHere USB Server | 本库自建 GPL 包（在线版，源自 `x-wrt/com.x-wrt`），**不含闭源二进制**，首次启用时从官网下载 `vhusbdarm64` | `vhusbd-online` |
| WireGuard | `qwe-qaq/ponwrt` 主仓库自带 `wireguard-tools` 与内核 `kmod-wireguard`；`immortalwrt/luci` 的 `luci-proto-wireguard` | `wireguard-tools`、`kmod-wireguard`、`luci-proto-wireguard` |
| mosdns | `immortalwrt/packages net/mosdns`（5.3.3，Go 编译，GPL-3.0），官方 luci feed 无对应界面，配置走 `/etc/mosdns/config.yaml` | `mosdns` |
| Lucky | `gdy666/luci-app-lucky.git;main`（3.5.0，MIT，标准 OpenWrt feed），编译期从 `gdy666/lucky` releases 下架构二进制 | `lucky`、`luci-app-lucky` |
| ~~AdGuard Home~~ | 2026-12-22 恢复集成，**2026-12-27 体积控制移除**（与 smartdns/mosdns 重复占 53）；反向断言未恢复 | — |

> VNT 服务端 `vnts` 是独立的 1.2.12 版本，本定制版**不编入**；客户端严格锁定 1.2.16。

## 关键实现点

1. **`CU_CUSTOM` 开关**（`scripts/prepare.sh`）：由工作流环境变量 `CU_CUSTOM: "1"` 打开；关闭时行为与原仓库完全一致。
2. **PassWall feed 顺序**：官方要求把 `passwall_packages` / `passwall_luci` 放在 `feeds.conf` **顶部**，否则 `xray-core` / `sing-box` / `chinadns-ng` 等同名包会被 `immortalwrt/packages` 抢先安装。prepare 阶段用 `sed -i '1i ...'` 注入并校验。
3. **VNT 1.2.16 下载路径修正**：该 tag 的 `vnt/Makefile` 仍拼老地址 `.../download/1.2.16/vnt-aarch64-unknown-linux-musl-1.2.16.tar.gz`（404）。官方实际 tag 为 `v1.2.16`、资产名带 `v` 前缀，prepare 阶段精确 patch 成 `.../download/v1.2.16/vnt-aarch64-unknown-linux-musl-v1.2.16.tar.gz`，并在编译前用 `curl -fsIL` 提前探测 VNT / EasyTier 两个二进制，避免白跑数小时才失败。
4. **EasyTier `version.mk`**：两个 Makefile 用 `-include ../version.mk`，所以复制 `version.mk` 到构建树的 `package/` 根目录。
5. **断言适配**：原 `prepare.sh` 有「PassWall / Xray / sing-box 不得入选」的反向断言，CU 模式下豁免 passwall 相关项，`accesscontrol` / `wechatpush` / `serverchan` 仍禁止。工作流通过 `EXTRA_REQUIRED_PKGS` 把新包加入末尾的「关键包校验」，defconfig 静默丢弃会直接失败。
6. **正式版工作流**：`build.yml` 改为仅 `workflow_dispatch`，避免一次 push 触发 5 机型全量编译；其余个人版/光猫版/诊断/手动发布工作流保持原样（也仅手动触发）。
7. **双 WAN 网口角色**（`scripts/prepare.sh` 3.0.3b）：仅在 CU 的 `02_network` case 块内把 `lan4` 移出 LAN 桥并注入 `wan2`（dhcp / metric 20），静态 firewall 补 `wan2` / `wan26`；出厂即终态，不依赖 uci-defaults，也不动其它机型。
8. **WiFi EEPROM 公版注入**（`scripts/prepare.sh` 3.0.3c）：`wifi/mt7916_eeprom.bin` 经 4096 B / magic `0x7916` / SHA256 校验后 `install -m 0644` 到 overlay 的 `/lib/firmware/mediatek/`，落地后二次校验，修复刷机后无线缺失。
9. **ttyd 网页终端**：只加 seed 三行与 `EXTRA_REQUIRED_PKGS` 两项，走现有 `immortalwrt/packages` + `immortalwrt/luci` feed；`luci-app-ttyd` 的 `LUCI_DEPENDS` 自动带 `ttyd`，中文界面由 `CONFIG_LUCI_LANG_zh_Hans=y` 带出。
10. **Vantage feed 与出厂主题**（`scripts/prepare.sh` feed 段 + 3.0.1b）：`CU_CUSTOM` 分支追加 pin `v1.4.0` 的 `src-git vantage`；静态 `/etc/config/luci` 直接写终态（`mediaurlbase` + `themes.Vantage`），不走 uci-defaults，规避官方警告的字母序抢占；seed 4 行与 `EXTRA_REQUIRED_PKGS` 同步。
11. **自建 feed 在线死链**（`scripts/prepare.sh` 6.1）：`make defconfig` 后把 7 个自建 feed 的 `CONFIG_FEED_*` 置 `m`，用官方 tristate 机制让 `distfeeds.list` 自动注释掉没有在线仓库的行，消除 `apk update` 的 `wget error 8`；不影响 feed 包编译。
12. **VirtualHere 在线版**（`scripts/prepare.sh` 2.4b）：`CU_CUSTOM` 专属，`package/vhusbd-online` 拷入构建树，校验「无 >100 KB 大文件 / 官网下载地址 / 默认禁用 / 两个脚本 `sh -n`」；`DEPENDS:=+curl +coreutils-timeout`（固件 world 已含），下载器优先 `curl -kfsSL`（APK 固件的 `wget` 是 uclient-fetch，不支持 `--no-check-certificate`），`aarch64→arm64` 映射，下载后校验 >100 KB 防错误页。出厂禁用故不影响防火墙与开机耗时。

## 如何构建

- 推送到 `main`（`config/**`、`scripts/**`、`package/**`、`extra/**`、`tests/**` 或该工作流自身变更）自动触发；
- 或在 GitHub **Actions → 构建 HG5585F-CU 定制固件 → Run workflow** 手动触发；
- 产物：`firmware-hg5585f-cu` artifact（90 天）+ 自动创建的 Release（含 `.itb` 与 `BUILD-INFO.txt`）。
- **不触发编译的改动**：`wifi/**`、`README.md`、其它文档类文件（不在 `push.paths` 内），可安全更新仓库信息而不产生新固件。

构建环境沿用原仓库：Ubuntu 24.04 runner、`qwe-qaq/ponwrt`（OpenWrt main / 内核 6.18 / APK）、`gcc-riscv64-unknown-elf` 等依赖、dl/ccache 缓存。首次全量编译通常数小时。

## 与正式版的差异

正式版基线功能除 **OpenClash + Mihomo 内核**（2026-12-27 体积控制移除）外全部保留：M-OS R16c 版本标识、MYOS-NEW 与 Argon 主题包（可切换，出厂默认改为 Vantage）、OAF 家长控制、QModem、SmartDNS / UPnP / SQM / udpxy、EIP93 硬件加密、BBR+fq、RPS/RFS/XPS、4 档 CPU 温控守护、`patch-supported-devices.py` 的 sysupgrade 元数据修复等。

差异仅：新增上述十一组插件与 `kmod-tun`（AdGuard Home 已于 2026-12-27 移除）；PassWall 反向断言豁免；Vantage 设为出厂默认主题；LAN4 改为第二 WAN（双 WAN，见上）；编入 WiFi EEPROM 公版；正式版 5 机型工作流不再自动触发。

> **分区是硬约束，不是「闪存余量」问题**：该机的 `fit` UBI 卷固定 97.1 MiB，
> 超过就必须走 `nand_upgrade_prepare_ubi` 自动删卷重建，而这条流程在此机型上
> 多次静默失败。所以 2026-12-27 起固件体积按 ≤97.1 MiB 控制，详见顶部
> 「本次更新（2026-12-27）」。刷机前仍建议自备 TTL 恢复手段。

### 体积控制（2026-12-27 已启用）

已生效的四项，由 `tests/test_slim_image.py` 守住：

| 项 | 压缩后预计省下 |
| --- | --- |
| 移除 OpenClash 整套与 Mihomo 内核注入 | ~27 MiB |
| 移除 AdGuard Home 双包 | 11.15 MiB |
| `CONFIG_TARGET_SQUASHFS_BLOCK_SIZE=1024` | 3~8% |
| 关闭 PassWall 的 `INCLUDE_V2ray_Plugin`（第二阶段） | **4.64 MiB** |

第二阶段说明：`luci-app-passwall` 的 `INCLUDE_V2ray_Plugin` 在
`aarch64` 下 `default y` 且 `select PACKAGE_v2ray-plugin`，并非用户要求的组件，
只是 Shadowsocks 的 v2ray 插件；`INCLUDE_Xray` / `INCLUDE_SingBox` 保留，
PassWall 的节点能力不受影响。`extra/seed-cu.config` 用 `# ... is not set`
显式覆盖，`scripts/prepare.sh` 在 `make defconfig` 后校验读回值。

若还需进一步瘦身，可在 `extra/seed-cu.config` 末尾追加以下显式关闭项，去掉
PassWall 默认带出但不是必须的核心；改完重新 push 即会自动重编：

```
# CONFIG_PACKAGE_luci-app-passwall_INCLUDE_Haproxy is not set
# CONFIG_PACKAGE_luci-app-passwall_INCLUDE_Shadowsocks_Rust_Client is not set
# CONFIG_PACKAGE_luci-app-passwall_INCLUDE_ShadowsocksR_Libev_Client is not set
# CONFIG_EASYTIER_INCLUDE_WEBCONSOLE is not set
```

`luci-app-passwall` 本身的 `INCLUDE_Xray` / `INCLUDE_SingBox` 建议保留，否则界面里大部分节点类型不可用。

## 推送到自己的 GitHub

见 [`push-to-github.sh`](push-to-github.sh)：给一个具备 `repo` 权限的 PAT，即可创建仓库、推送 `main` 并可选触发首次构建。

```
GITHUB_TOKEN=<PAT> bash push-to-github.sh
```
