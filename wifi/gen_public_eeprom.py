#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
从 5 份逐台 MT7916 WiFi EEPROM 校准数据生成「公版」（通用版）。

来源：C:\\baks 下 5 台 HG5585F 同平台（AN7581/EN7581）机器的
      mtd13-factory.bin -> JFFS2 -> /wlan/AX3000_RT30xxEEPROM_5.bin 前 4096 字节。
每份 4096 字节，头部 LE16=0x7916（MT7916）。

生成规则（详见 wifi/README.md）：
  1) 逐字节比较 5 份，得到「共识字节」与「差异字节」；
  2) 设备唯一字段（5 台取值完全不同、且已验证通用模板此处全 0）清零；
  3) 公版 A（主产物 mt7916_eeprom.bin）：取 5 台中与其余差异总和最小的
     「最典型样本」(medoid)，再清零唯一字段 —— 射频校准字节全部来自
     同一台真实连续数据，不做跨样本拼接；
  4) 公版 B（对照 mt7916_eeprom_consensus.bin）：共识字节 + 其余差异
     字节取 5 台中位数（奇数样本，中位数必为某台真实值），再清零唯一字段。

用法：
  python3 wifi/gen_public_eeprom.py --source-dir <含 5 份 *-mt7916_eeprom.bin 的目录>
可选：
  --out-dir <输出目录，默认脚本所在目录>
  --report   <差异报告输出路径，默认 <out-dir>/diff-report.txt>
源文件 SHA256 硬编码在 SOURCES 中，任一不符即终止，避免用错样本。
"""

import argparse
import hashlib
import itertools
import pathlib
import statistics
import sys

SOURCES = {
    "68DECE165700-mt7916_eeprom.bin": "dddb6c0ce72d04857422eab48621130b4399ae46a69ce47141343e398817efc1",
    "D069FF3F1850-mt7916_eeprom.bin": "24f6555bc1765ea80398f5146dd10d30b9d3d564214c87216639dafb92463e42",
    "D069FF41CB20-mt7916_eeprom.bin": "48087e166d534dd547f8940ad417454a499daeae4184968a2ad1e31b2f8b6c79",
    "D069FF4AF180-mt7916_eeprom.bin": "b6602ec9091414fd1a868ba3b3c0af9d3cd5c058683372419ea5e688347d43f0",
    "F0ABF35E1F50-mt7916_eeprom.bin": "edd8db148a517a7f837655d88d1c67f27ad81f68afe5fd02c6d6888af08f1a37",
}

# 设备唯一字段：5 台取值完全不同、跨度大，且已验证通用模板
# (MT7916_iPAiLNA_EEPROM.bin, sha256 119914b9...) 在这些偏移全为 0x00。
# 0x30/0x31、0x35、0x3C/0x3D 为头部出厂写入字段；
# 0xC8-0xCF 为 8 字节设备唯一标识（非目录 MAC，5 份 EEPROM 内均无自身 MAC 序列）。
DEVICE_UNIQUE = [0x30, 0x31, 0x35, 0x3C, 0x3D] + list(range(0xC8, 0xD0))

EXPECT_SIZE = 4096
MAGIC = b"\x16\x79"


def sha256(b: bytes) -> str:
    return hashlib.sha256(b).hexdigest()


def load_sources(d: pathlib.Path):
    out = {}
    for name, want in SOURCES.items():
        p = d / name
        if not p.is_file():
            sys.exit(f"错误：缺少源文件 {p}")
        b = p.read_bytes()
        if len(b) != EXPECT_SIZE:
            sys.exit(f"错误：{name} 大小 {len(b)} != {EXPECT_SIZE}")
        got = sha256(b)
        if got != want:
            sys.exit(f"错误：{name} SHA256 不符\n  期望 {want}\n  实际 {got}")
        if b[:2] != MAGIC:
            sys.exit(f"错误：{name} 头部 magic 不是 0x7916")
        out[name] = b
    return out


def diff_positions(blobs):
    return [i for i in range(EXPECT_SIZE) if len({b[i] for b in blobs}) > 1]


def to_ranges(pos):
    if not pos:
        return []
    out, s, p = [], pos[0], pos[0]
    for x in pos[1:]:
        if x != p + 1:
            out.append((s, p))
            s = x
        p = x
    out.append((s, p))
    return out


def medoid(data):
    score = {
        k: sum(
            sum(1 for x, y in zip(v, data[o]) if x != y)
            for o in data if o != k
        )
        for k, v in data.items()
    }
    return min(score, key=score.get), score


def build(data, diffs):
    base, score = medoid(data)
    blobs = list(data.values())

    # 公版 A：最典型样本 + 唯一字段清零
    a = bytearray(data[base])
    for i in DEVICE_UNIQUE:
        a[i] = 0x00

    # 公版 B：共识 + 差异取中位数，再清零唯一字段
    b = bytearray(data[base])
    for i in diffs:
        b[i] = int(statistics.median([x[i] for x in blobs]))
    for i in DEVICE_UNIQUE:
        b[i] = 0x00

    return base, score, bytes(a), bytes(b)


def report(data, diffs, base, score, pub, consensus):
    L = []
    L.append("MT7916 WiFi EEPROM 公版生成报告")
    L.append("=" * 60)
    L.append(f"样本数: {len(data)}  每份: {EXPECT_SIZE} 字节")
    L.append(f"共识字节: {EXPECT_SIZE - len(diffs)}  差异字节: {len(diffs)}")
    L.append(f"差异区间数: {len(to_ranges(diffs))}")
    L.append(f"最典型样本(medoid): {base}")
    L.append("")
    L.append("各样本到其余样本的差异字节总和:")
    for k, v in sorted(score.items(), key=lambda x: x[1]):
        L.append(f"  {k}: {v}" + ("   <== medoid" if k == base else ""))
    L.append("")
    L.append("设备唯一字段(公版中清零):")
    L.append("  " + ", ".join(f"0x{i:04X}" for i in DEVICE_UNIQUE))
    L.append("")
    L.append("差异区间逐台取值 / 中位数:")
    for s, e in to_ranges(diffs):
        L.append(f"  0x{s:04X}-0x{e:04X} ({e - s + 1} bytes)")
        for k, v in data.items():
            L.append(f"    {k}: " + " ".join(f"{x:02X}" for x in v[s:e + 1]))
        med = [int(statistics.median([x[i] for x in data.values()])) for i in range(s, e + 1)]
        L.append("    中位数  : " + " ".join(f"{x:02X}" for x in med))
    L.append("")
    L.append("产物:")
    for name, blob in (("mt7916_eeprom.bin (公版A/主产物)", pub),
                       ("mt7916_eeprom_consensus.bin (公版B/对照)", consensus)):
        L.append(f"  {name}")
        L.append(f"    size   = {len(blob)}")
        L.append(f"    sha256 = {sha256(blob)}")
        L.append(f"    magic  = {blob[:2].hex()} (LE16 0x7916)")
    L.append("")
    L.append("与已验证通用模板 MT7916_iPAiLNA_EEPROM.bin (119914b9...) 的关系:")
    L.append("  该模板为社区通用校准，与本批 5 份真实校准约差 238 字节；")
    L.append("  本公版取自本批 HG5585F-CU 同平台真实校准，仅 64 字节存在台间差异。")
    return "\n".join(L) + "\n"


def main():
    ap = argparse.ArgumentParser(description="从 5 份逐台 EEPROM 生成公版")
    ap.add_argument("--source-dir", required=True, help="含 5 份 *-mt7916_eeprom.bin 的目录")
    ap.add_argument("--out-dir", default=str(pathlib.Path(__file__).resolve().parent))
    ap.add_argument("--report", default=None)
    args = ap.parse_args()

    src = pathlib.Path(args.source_dir)
    out = pathlib.Path(args.out_dir)
    out.mkdir(parents=True, exist_ok=True)
    rp = pathlib.Path(args.report) if args.report else out / "diff-report.txt"

    data = load_sources(src)
    diffs = diff_positions(list(data.values()))
    base, score, pub, consensus = build(data, diffs)

    (out / "mt7916_eeprom.bin").write_bytes(pub)
    (out / "mt7916_eeprom_consensus.bin").write_bytes(consensus)
    rp.write_text(report(data, diffs, base, score, pub, consensus), encoding="utf-8")

    print(report(data, diffs, base, score, pub, consensus))
    print(f"已写出: {out/'mt7916_eeprom.bin'}, {out/'mt7916_eeprom_consensus.bin'}, {rp}")


if __name__ == "__main__":
    main()
