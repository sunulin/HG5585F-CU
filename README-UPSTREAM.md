# AN7581 FTTR 光猫第三方固件

基于 [pbs05/ponwrt](https://github.com/pbs05/ponwrt)（OpenWrt main / 内核 6.18，APK 包管理）为 Airoha AN7581 平台 FTTR 光猫定制的固件，GitHub Actions 全自动构建，产物发布在 [Releases](https://github.com/luxinxin0378-create/an7581-HG5585-md-mf/releases)。

## 支持机型

| 机型 | 平台 | 说明 |
|---|---|---|
| 诺基亚 XG-040G-MD    | AN7581 | FTTR 主猫 |
| 诺基亚 XG-140G-MD    | AN7581 | FTTR 主猫；复用 040G-MD 平台/DTS，支持 2.5G WAN |
| 诺基亚 XG-040G-MF    | AN7583 | FTTR 主猫 |
| 烽火 HG5382a         | AN7581 | FTTR 主猫 |
| 中兴 HG5585F-CT / CU | AN7581 | FTTR 主猫 |
| 华三 HM2004-DU | AN7581 + MT7916 | FTTR 母猫（首刷前务必备份 factory 分区） |

## 固件版本

| 版本 | 后缀 | 定位 |
|---|---|---|
| 正式版 | `B27` | 五机型全家桶，功能完整 |
| 个人版 | `P27` | MD/MF 专享，QModem 4G/5G 全功能 + 更多插件 |
| 光猫版 | `M27` | 极简 PON 桥接，仅基础光猫功能 |


## 全版本内置

- **远程访问**：不集成 ，请用自建方案
- 常用插件：SmartDNS / UPnP / SQM 智能队列（全中文）
- EIP93 硬件加密引擎 + cryptodev、**CPU AES 硬件加速（ARMv8 Crypto Extensions / NEON 位切片，仅 XG-040G-MF）**、CPU 超频（devmem 路径）、airoha NPU 界面
- 概览页 CPU 频率 / 温度 / 编译时间全部正常显示（autocore + 直读内核节点）
- 固件版本显示 **M-OS R16b**（`openwrt_release` / `banner` / `os-release` 统一注入，不再显示 SNAPSHOT）
- 中文界面（luci-i18n-zh-cn）、Argon 主题、kmod-tcp-bbr + kmod-sched（BBR + fq pacing）、R16b 统一调优（4 档 CPU 温控守护 + RPS/RFS/XPS + fq/BBR + NAPI/conntrack/TCP）
- HG5585F-CT 带 WiFi 构建依赖 `gcc-riscv64-unknown-elf` / `binutils-riscv64-unknown-elf`（编译 MT7916 NPU 固件补丁），工作流已自动安装并在 prepare 阶段预检
- QModem 全功能 v3.2.0（短信转发 / TTL 修整 / QFirehose）、USB 4G/5G 驱动栈（QMI/PPP/MT7xx）、FileBrowser、SMB 开箱即用、CPU 频率调节界面

## 按需求移除（不回滚）

- PassWall / Xray / sing-box、上网时间控制（accesscontrol）、微信推送（wechatpush）
- ddnsto 远程访问
- 网络唤醒（WOL）、网络带宽监视器（nlbwmon）

> 2026-12-22 起，本清单有两项按用户新指令恢复集成，不再属于「移除」项：
> **Tailscale**（`immortalwrt/packages net/tailscale` 1.106.4 主包 + 第三方
> `luci-app-tailscale` v1.2.6 的 LuCI 界面）与 **AdGuard Home**。相应反向断言已解除，
> 改由 CU seed 与 `EXTRA_REQUIRED_PKGS` 正向校验。
>
> 2026-12-27 体积控制：**AdGuard Home** 再次从 CU seed 正向选中里移除（与
> `smartdns` / `mosdns` 重复占 53 端口、且固件超出 97.1 MiB 的 `fit` 卷），
> 同时移除上游自带的 **OpenClash + Mihomo 内核**并把 squashfs 压缩块提到
> 1024 KiB。注意「不集成」反向断言**并未恢复**，只是取消正向选中；
> Tailscale 与 `luci-app-tailscale` 保持集成。详见 [README.md](README.md) 顶部章节。

构建脚本里有反向断言：上面这些包一旦被依赖残留带入 `CONFIG_PACKAGE_*=y`，构建直接失败，不会悄悄进固件。

## 刷机注意

- **HM2004-DU 首刷必做**：先备份 factory 分区（决定路由模式的原厂数据）
  ```sh
  cat /proc/mtd   # 确认 factory 分区编号
  dd if=/dev/mtd5 of=/tmp/factory.bin   # 编号按实际替换
  ```
- 通用升级：LuCI「系统 → 备份/升级」上传对应 `.itb`，保留配置升级
- 刷机有变砖风险，请自备 TTL 恢复手段

## R16c 变更（2026-12-19）

- 修复 R16b 的 `patch-supported-devices.py` 没有真正清理已有重复 `SUPPORTED_DEVICES` 条目：
  现在会在补全前按设备块合并去重（保留一行），仍保持幂等和只增不删其他内容。
- 修正 R16b 正式版 Release 标题漏写 `-CT` 的问题（`HG5585F-CT`）。
- 版本升到 **R16c**。

## R16b 变更（2026-12-19）

- **修复 HG5585F-CT 带 WiFi 编译失败**：`airoha-en7581-mt7916-npu-firmware` 的 `Build/Compile`
  会运行 `tools/tdma_retry.py`，该脚本在编译期调用 `riscv64-unknown-elf-gcc` / `nm` / `objcopy`
  现场编译 RV32 去重补丁；GitHub runner 默认没有这套裸机工具链，导致
  `FileNotFoundError: 'riscv64-unknown-elf-gcc'`，只有带 WiFi 的 HG5585F-CT 失败、其余 4 个机型正常。
  - 三个工作流（`build.yml` / `build-personal.yml` / `build-pon.yml`）的依赖安装统一加入
    Ubuntu 包 `gcc-riscv64-unknown-elf`、`binutils-riscv64-unknown-elf`，并增加工具链版本校验步骤。
  - `scripts/prepare.sh` 在 `make defconfig` 后对 WiFi 机型（`hg5585f-ct` / `hg5585f-cu` /
    `h3c_hm2004-du`）断言 `kmod-mt7915e`、`kmod-mt7916-firmware`、
    `airoha-en7581-mt7916-npu-firmware`、`wpad-openssl` 均已选中，并提前检查
    `riscv64-unknown-elf-{gcc,nm,objcopy}`，缺失时在编译前给出明确报错。
  - `build.yml` 的 push 路径过滤补上 `.github/workflows/build.yml`，避免只改工作流不触发验证构建。
- **修复光猫版保留配置升级被首启脚本重置**：`extra/prepare-pon.sh` 此前仍写
  `99-lan-ip` / `99-timezone` / `99-lang`，每次 sysupgrade 后首启都会把用户改过的 LAN IP、
  时区/语言覆盖回默认；现与正式版/个人版一致，改为 patch `config_generate` 出厂默认值
  （LAN 192.168.2.1、hostname 机型名、Asia/Shanghai、国内 NTP）+ 静态 `files/etc/config/luci`。
  同时光猫版概览页补齐 `pon-status.json` rpcd file ACL（温度/频率/`fs.exec` 授权）。
- **修复 supported_devices 补丁产生重复条目**：原三处 `sed` 链式追加会在 `ct`↔`ct-usb-sfp`、
  `md-ubi`↔`md-ubi-usb-sfp` 成对规则间互相命中，导致同一设备块重复写入同名条目；
  新增 `scripts/patch-supported-devices.py`，按设备块只补缺失 compatible 名、幂等且校验，
  三种版本准备脚本统一调用（正式版额外补 `fiberhome,hg5382a`）。
- **其他代码修复**：
  - `extra/prepare-personal.sh` / `extra/prepare-pon.sh` 增加 `MODEL:SUBTARGET` 白名单校验，
    防止用错机型/子目标组合白跑数小时。
  - `scripts/build.sh` / `extra/build-extra.sh` 的 `BUILD-INFO.txt` 改为从源码仓库 origin
    动态读取来源（此前固定写死 `pbs05/ponwrt`，正式版实际克隆的是 `qwe-qaq/ponwrt`）。
- 版本升到 **R16b**（固件命名 `arioha-<机型>-R16b-<批次>-<月>-<日>.itb`，版本显示 M-OS R16b）。

## R16a 变更（2026-12-19）

- **代码审查修复**：
  - 光猫版移除旧的 `98-dns-cache`（`cachesize=2000`），不再把上游默认 8000 反手调小
  - OAF：`files/fwx.config` 的 `disable_hnat` 由 `0` 改为 `1`，与 `appfilter.init` 首启默认值一致；Makefile 补上 `fwx.config → /etc/config/fwx` 安装（此前 `conffiles` 指向未安装文件），appfilter 升 r11
  - 删除仓库误提交的 vim 交换文件 `.dashboard.htm.swp`
  - `cpu-thermal-tuning` 的 ondemand 参数同时兼容全局 `cpufreq/ondemand` 与按 policy 的 `policy*/ondemand` 布局，数值写入前做非数字保护，新增 `reload_service` 重载即重施参数
- **CPU 温度优化升级**：温控守护改为 4 档——≥70°C→0.9GHz、≥78°C→0.8GHz、≥85°C→最低可用频点（自动读取 `scaling_available_frequencies`，缺省 600MHz）；温度取全部 CPU/SOC 相关 `thermal_zone` 的最高值（按 `type` 匹配 cpu/soc/airoha/core/package/tsens，无匹配才回退全部传感器最高值），不再只盯 `thermal_zone0`
- **网络速度与转发优化升级**：
  - 三个版本种子统一加入 `kmod-sched`（提供 `sch_fq`），`net.core.default_qdisc=fq`，让 BBR 走完整 fq pacing 而不是内部 pacing 退化路径；`net-forward-tuning` 在 START=95 预加载 `tcp_bbr`/`sch_fq` 并二次确认 `tcp_congestion_control=bbr`
  - START=95 预加载 `nf_conntrack` 并把哈希桶 `hashsize` 扩到 16384（`nf_conntrack_max 65536 / 4`），大连接表查找不再退化
  - RPS/RFS 单队列 RFS 流表上限 16384 → 32768，充分使用 65536 全局表
- 版本升到 **R16a**。

## R16 变更（2026-12-17）

- **固件版本不再显示 SNAPSHOT**：新增 `scripts/patch-version.sh`，构建时把上游 `include/version.mk` 的版本默认值改为 `M-OS` / `R16` / 构建日期，`/etc/openwrt_release`、`/etc/banner`、`/usr/lib/os-release` 同步生效；LuCI 状态页、M-OS 首页/侧栏/页脚、SSH 登录 banner 均显示 **M-OS R16**。构建末尾校验 `openwrt_release` 含 `SNAPSHOT` 直接失败。
- **修复调优脚本开机不自启**：`cpu-thermal-tuning`、`ppe-tune` 之前只写进 `/etc/init.d`，缺少 `/etc/rc.d/S*` 软链，开机实际没有运行。R16 新增统一安装器 `scripts/install-tuning.sh`，正式版 / 个人版 / 光猫版全部安装并创建 `S90cpu-thermal-tuning`、`S95net-forward-tuning`、`S99ppe-tune` 自启软链（带断链校验）。
- **CPU 温度优化升级（全版本覆盖）**：
  - 静态限频保持 1.0GHz；ondemand 更保守：`up_threshold=90`、`sampling_down_factor=20`、`sampling_rate=100ms`、`ignore_nice_load=1`，关闭 `boost` 与 `io_is_busy`
  - 新增 `/usr/sbin/cpu-thermal-guard` 温控守护：≥78°C 降到 0.8GHz，≥70°C 降到 0.9GHz，≤62°C 逐级恢复 1.0GHz（带滞回，仅档位变化时写 sysfs，不干扰手动调频）
  - 个人版 / 光猫版此前没有 CPU 温控，本次一并覆盖
- **网络速度与转发能力优化（全版本覆盖）**：
  - RPS/RFS：改为按在线 CPU 动态生成掩码（AN7581 4 核→`f`，AN7583 2 核→`3`，不再写死 `e`）；全局流表 `32768 → 65536`，按 RX 队列数均分；多发送队列启用 XPS 轮询绑定；网卡热插拔自动应用
  - NAPI：`netdev_max_backlog 8192 → 16384`、`netdev_budget=1000`、`netdev_budget_usecs=8000`、`gro_normal_batch=16`、`somaxconn=4096`
  - conntrack/TCP：`net-forward-tuning`（`START=95`）在防火墙/网络就绪后二次应用 sysctl（修复 `nf_conntrack` 尚未加载时 `net.netfilter.*` 被静默跳过）；缩短 UDP / time_wait / close_wait 超时；`tcp_fastopen=3`、`tcp_slow_start_after_idle=0`、`tcp_mtu_probing=1`、`tcp_tw_reuse=1`、`tcp_max_syn_backlog=8192`；临时端口范围扩到 `10240-65535`（代理/Mihomo 大量出站连接不再耗尽端口）
  - PPE：`bind_rate` 保持 2，改为带重试的 procd init 并补自启软链
  - 说明：OAF 默认 `disable_hnat=1` 仍会关闭硬件流卸载（否则应用过滤失效），以上调优针对软件转发路径充分榨取多核
- 版本升到 **R16**。

## R15 变更（2026-12-16）

- 修复左侧导航栏/首页菜单打不开：旧的 `shell.js` 浏览器缓存与新页面不匹配。
  脚本改名为 `app-shell.js` 并更新版本查询，强制浏览器重新加载；侧栏、折叠菜单和首页导航恢复。
- 登录页与登录后品牌图标仍显示旧图：所有 `brand.png` 引用增加新版本参数，绕过旧缓存；左上/登录图标统一为苹果图标。
- **删除手机上报拦截功能**：移除 `phone-report-block` 包、右上角开关、`phone-block.js`、控制器接口、后台脚本和内置清单。
- 保留 M-OS 品牌、已移除的搜索设置、CPU 温度优化、XG-140G 显示修复和 5 机型支持。
- 版本升到 **R15**。

## R13d 变更（2026-12-16）

- 删除 MYOS 侧栏的“搜索设置”输入框及对应筛选逻辑。
- 界面中所有可见的 `MYOS` / `MYOS-NEW` 文案统一改为 `M-OS`（标题、侧栏、登录页、页脚、向导、CSV 文件名、主题版本）。
- 左上角品牌图标替换为苹果图标（`brand.png`，512×512，透明背景）。
- 版本升到 **R13d**。

## R13b 变更（2026-12-15）

- 修复 XG-140G-MD 在 LuCI/ubus 中显示为 XG-040G-MD 的问题：为 140G 生成独立 DTS，
  `model` 改为 `Nokia XG-140G-MD (UBI)`；`compatible` 仍以 040G 为首，保留
  原 040G 的 network/PON/升级 board_name 映射与刷机兼容性。
- CPU 温度优化（全部型号）：新增 `/etc/init.d/cpu-thermal-tuning`，每次启动生效：
  - AN7581/AN7583 最高频从 1.2GHz 限制到 1.0GHz
  - ondemand `up_threshold=85`、`sampling_down_factor=10`、`sampling_rate=100000`
  - 关闭 CPU boost，启用 ignore_nice_load
- 版本升到 **R13b**。

## R13a 变更（2026-12-15）

- 新增 **XG-140G-MD** 固件：复用 XG-040G-MD 平台/DTS，镜像 metadata 同时支持 `nokia,xg-140g-md-ubi` 与 `nokia,xg-040g-md-ubi`。
- 新增 **HG5585F-CT** 固件（AN7581 + MT7916D）；构建时自动带入 MT7916/无线包。
- **内存/固件占用优化（全部型号）**：MYOS-NEW 删除未使用的 C2000/C5800/C8 产品图和背景视频（约 15MB），登录品牌图从 1254×1254 压缩到 512×512；保留通用设备图标与完整面板功能。
- AES：AN7581 型号统一走 ARM64/NEON/BS 软件 AES；AN7583 MF 走 ARMv8 CE 硬件 AES。
- 版本升到 **R13a**。

## R13 变更（2026-12-14）

- 删除 MYOS-NEW 侧栏的“打赏支持”“冠名支持”外链。
- 删除连续点击固件版本（snapshot）8 次唤起的插件认证弹窗、`myosmyos` 隐藏入口及 `admin/myos/unlock` 接口。
- 移除主题中的 `unlock.js`、对应 CSS 和控制器路由，避免隐藏认证入口残留。
- 版本升到 **R13**。

## R12 变更（2026-12-13）

- 从 `immortalwrt-by-MYOS` 提取 **MYOS-NEW 通用 UI 面板/主题**，作为三机型默认界面：
  - 首页卡片：CPU/内存/温度/存储、网口、流量、无线、版本等
  - 深色毛玻璃/浅色、手机导航、侧栏搜索、全局通知
  - 适配未知机型为通用设备标记；本固件三机型均按 generic 展示
- 原 Argon 主题保留为回退，可在「系统 → 系统 → 语言和界面 → 设计」切换。
- 默认主题写入 `/etc/config/luci`，并由主题自带的 `99-myos-new` 首启注册。
- 版本升到 **R12**。

## R11 变更（2026-12-12）

- **HG5382A**：移除 QModem 全家（含短信转发）和打印服务器（p910nd / kmod-usb-printer / printer-support）；MD/MF 保持原有 QModem 与打印功能。
- **HG5382A / MD（AN7581）**：软件 AES 路径更新为 ARM64 + NEON/bit-sliced（BS）+ XTS，关闭 ARMv8 Crypto Extensions 指令路径（AN7581 Cortex-A53 不支持）。
- **XG-040G-MF（AN7583）**：硬件 AES 保持 ARMv8 Crypto Extensions，并补齐 NEON 回退、BS、XTS；构建时新增实际内核 `.config` 断言。
- **OAF**：修正 feed 中 `open-app-filter` 目录漏清理导致旧版 appfilter/kmod 混装的问题；新固件强制使用本地 7.0.3-r10。
- 三机型回归测试与构建前 AES/QModem/打印包断言全部通过后才允许出包，版本升到 **R11**。

## OAF 家长控制（内置）

自 R09 起，HG5382A / MD / MF 固件自动编入 OAF；R10 增加主程序与 LuCI 的接口配对检查，防止旧 `appfilter` 主程序与新版 `fwx/common` 界面混装导致特征库导入失败：

- `package/OpenAppFilter/`：`appfilter`（用户态）、`luci-app-oaf`（界面）、`oaf`（内核模块）源码
- `package/oaf-feature/`：独立特征库 `feature.bin`（887 应用，v4.0）
- `config/seed.config`、`extra/seed-personal.config`、`extra/seed-pon.config` 已选中
  `appfilter` / `kmod-oaf` / `luci-app-oaf` / `oaf-feature` 及依赖
- `scripts/prepare.sh` 会把两个 package 目录复制进 PonWrt 构建树，并调用 `scripts/check-oaf-interface.py` 校验：
  - 内核模块含 FORWARD 方向修复
  - 用户态含 `import_feature` API，并注册 `fwx/common`
  - LuCI 调用 `fwx/common`，不得再调用旧 `appfilter` 对象
  - `appfilter` 包不内嵌 `feature.bin`，不依赖 libcurl
  - LuCI 含“导入特征库”标签
  - 特征库 SHA256 必须匹配
- `tests/` 回归测试在 GitHub Actions 三机型编译前运行，接口不匹配时会直接阻断构建
- 特征库与应用端仍是分开的：升级 `appfilter` 不会覆盖 `feature.bin`；特征库可在
  LuCI「应用过滤 → 特征库 → 导入特征库」或 `ubus call fwx common` 单独导入校验。
- HNAT/flow offload 默认关闭，避免硬件转发绕过 OAF；如改回 `disable_hnat=0`，
  会出现用户列表无应用、应用记录为空。

## 构建

- 推送到 `main`（`config/**`、`scripts/**`、`package/**` 变更）自动触发正式版构建
- 手动触发：Actions 页 `build-personal.yml`（个人版）、`build-pon.yml`（光猫专版）
- 脚本结构：`scripts/prepare.sh`（正式版）、`extra/prepare-personal.sh`（个人版）、`extra/prepare-pon.sh`（光猫版）；包清单见 `config/seed.config`、`extra/seed-*.config`

## 致谢

[pbs05/ponwrt](https://github.com/pbs05/ponwrt) · [Openwrt-Passwall](https://github.com/Openwrt-Passwall) · [linkease/iStore](https://github.com/linkease/istore)  · myos作者· immortalwrt 团队
