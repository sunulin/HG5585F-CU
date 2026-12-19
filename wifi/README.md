# 无线修补：MT7916 WiFi EEPROM 公版

## 结论

本目录提供一份**公版（通用）MT7916 WiFi EEPROM 校准文件** `mt7916_eeprom.bin`，由用户提供的 5 份逐台真实校准数据生成，用于修补刷机后 `iw phy` 无输出、LuCI 无「无线」页、日志报 `Direct firmware load for mediatek/mt7916_eeprom.bin failed (-2)` 的问题。

`wifi/mt7916_eeprom.bin` 可直接作为 `/lib/firmware/mediatek/mt7916_eeprom.bin` 使用。

| 产物 | 说明 | SHA256 |
| --- | --- | --- |
| `mt7916_eeprom.bin` | **主产物（公版 A）**：最典型样本 + 设备唯一字段清零 | `2d390674714ff3aaa9b5ff7c3c0b22a20b08f9416be0207ad177a6e93304dabe` |
| `mt7916_eeprom_consensus.bin` | 对照（公版 B）：逐字节中位数共识版 | `27decaa8313bca525f434412428c5f119076656f7f6b51f1c5badffd3cdaa375` |
| `gen_public_eeprom.py` | 可复现生成脚本（校验源 SHA256） | — |
| `diff-report.txt` | 完整差异报告（逐区间、逐台取值、中位数） | — |
| `SOURCE-SHA256SUMS.txt` | 5 份来源及 PON table 校验清单 | — |

## 依据：5 份数据长什么样

5 份来源为同平台（AN7581/EN7581，HG5585F 系列）5 台机器的 `mtd13-factory.bin` → JFFS2 → `/wlan/AX3000_RT30xxEEPROM_5.bin` 前 4096 字节，均为 4096 B、头部 LE16 = `0x7916`。提取结果已用社区独立实现 `jffs2_extract.py` 交叉验证逐字节一致。

逐字节比对结论：

- **4032 字节完全一致（98.4%）**，仅 **64 字节**有台间差异，分布在 **16 个区间**；
- 5 份 EEPROM 内**均不含**各自目录名对应的 MAC 字节序列，末尾无 CRC 填充区；
- 差异分两类：
  1. **设备唯一字段（13 字节）**：`0x30/0x31`、`0x35`、`0x3C/0x3D`（头部出厂写入），`0xC8-0xCF`（8 字节设备唯一标识）。5 台取值完全不同、跨度大（`0x2E65`～`0xB185`），不是校准微调；且**已验证可用的通用模板** `MT7916_iPAiLNA_EEPROM.bin`（sha256 `119914b9…`）在这些偏移**全为 `0x00`**。
  2. **逐台射频校准微调（51 字节）**：`0x24C-0x257`、`0x465`、`0x495-0x4BE`、`0x991-0x9AA` 等，取值集中在 `0x81`～`0xA7` / `0xB6`～`0xC4` 窄幅区间，是各台出厂实测的 Tx power / 频偏校准差异。

> 对照：此前刷机包里的通用模板 `MT7916_iPAiLNA_EEPROM.bin` 与本批 5 份真实校准约差 **238 字节**，属社区通用模板；本公版取自本批同平台真实校准，台间差异只有 64 字节，理论上更贴近这批硬件。

## 生成规则

1. 逐字节比较 5 份，得出共识字节与 64 个差异字节；
2. 13 个设备唯一字段清零（与已验证通用模板对齐，避免把某台的 MAC/唯一标识带给所有机器）；
3. **公版 A（主产物）**：取 5 台中「与其余 4 台差异总和最小」的最典型样本（medoid，本批为 `D069FF3F1850`，总分 204），再清零唯一字段。这样射频校准字节全部来自同一台真实连续数据，**不做跨样本拼接**，避免功率表被拼出不单调的组合；
4. **公版 B（对照）**：共识字节 + 其余差异字节取 5 台中位数（奇数样本，中位数必为某台真实值），再清零唯一字段。统计上更"平均"，但相邻字节可能来自不同样本，故仅作对照。

复现：

```
python3 wifi/gen_public_eeprom.py --source-dir <含 5 份 *-mt7916_eeprom.bin 的目录>
```

脚本硬编码 5 份源 SHA256，任一不符立即终止；输出两个产物与 `diff-report.txt`。

**质量校验结果**：
- 公版 A 与最典型样本仅差 **13 字节**（即清零的唯一字段），与其它 4 台差 48～56 字节；
- 公版 B 与 5 台差 34～50 字节；
- 两份产物**没有任何超出已知 64 个差异位的改动**，magic 头 `0x7916`、4096 字节均正确。

## 接入固件（已接入，2026-12-19 22:37）

本仓库 `scripts/prepare.sh` 的 `OVL="$SRC/files"` 是 OpenWrt `files/` overlay 机制，3.0.3c 段把公版落地：

```
# 先校验来源：4096 B / 头部 LE16 = 0x7916 / sha256 = 2d390674…dabe
mkdir -p "$OVL/lib/firmware/mediatek"
install -m 0644 "$REPO/wifi/mt7916_eeprom.bin" \
        "$OVL/lib/firmware/mediatek/mt7916_eeprom.bin"
# 再校验 overlay 内落地文件的 SHA256，不符即中断构建
```

固件首启时 `/lib/firmware/mediatek/mt7916_eeprom.bin` 已存在，`kmod-mt7915e` 加载不再报 `Direct firmware load for mediatek/mt7916_eeprom.bin failed (-2)`。编译日志会出现 `WiFi EEPROM 公版已注入 … (4096 B, sha256 2d390674714f…)` 一行可供核对。

改 `scripts/prepare.sh` 命中 `build-hg5585f-cu.yml` 的 `push.paths`（`scripts/**`），**推送即触发新固件编译**；本次与双 WAN 一起提交并重新触发全量编译（先前那次不带公版的编译已取消）。

对**已在运行的机器**，也可以不改固件，直接把 `mt7916_eeprom.bin` 传到 `/tmp` 后按刷机包里 `install_wifi_fix.sh` 的方式写入 `/lib/firmware/mediatek/mt7916_eeprom.bin` 并重启（脚本会校验 SHA256 并备份原文件）。

## 风险与回退

- 逐台射频校准本质每台唯一，公版只能保证 WiFi **能正常工作**，信号/速率未必最优。若手上有**本机**刷机前导出的 EEPROM，应优先用本机那份替换 `/lib/firmware/mediatek/mt7916_eeprom.bin`。
- 公版与对照版均已清零设备唯一字段；如发现驱动需要该 8 字节标识，可回退到 `gen_public_eeprom.py` 里去掉 `DEVICE_UNIQUE` 的 `0xC8-0xCF` 后重新生成。
- 覆盖前请备份原文件；刷机前自备 TTL 恢复手段。
