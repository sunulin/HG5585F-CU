#!/usr/bin/env python3
"""补全 airoha image 设备块里的 SUPPORTED_DEVICES（sysupgrade 元数据校验用）。

上游 an7581/an7583 的 image 定义里，fiberhome/nokia 各变体交叉写了对方的
compatible 名、h3c/nokia 部分设备完全没有 SUPPORTED_DEVICES，导致
fwtool_check_image 报「Device not supported by this image」或
「Image metadata not present」。本脚本按设备块精确补全缺失的 compatible 名：
  - 只增不删，保留上游已有条目
  - 每个设备块只补缺失项，不产生重复条目（可重复执行，幂等）
  - 新增行追加在块内已有 SUPPORTED_DEVICES 行之后；没有则插在 DEVICE_DTS 之后

用法：patch-supported-devices.py <an7581.mk> <an7583.mk> [--formal]
  --formal  额外补 fiberhome_hg5382a（正式版构建包含该机型）
"""
import pathlib
import re
import sys

AN7581_RULES = {
    "fiberhome_hg5585f-ct": ["fiberhome,hg5585f-ct", "fiberhome,hg5585f-ct-usb-sfp"],
    "fiberhome_hg5585f-ct-usb-sfp": ["fiberhome,hg5585f-ct", "fiberhome,hg5585f-ct-usb-sfp"],
    "fiberhome_hg5585f-cu": ["fiberhome,hg5585f-cu", "fiberhome,hg5585f-cu-usb-sfp"],
    "fiberhome_hg5585f-cu-usb-sfp": ["fiberhome,hg5585f-cu", "fiberhome,hg5585f-cu-usb-sfp"],
    "nokia_xg-040g-md-ubi": ["nokia,xg-040g-md-ubi", "nokia,xg-040g-md-ubi-usb-sfp"],
    "nokia_xg-040g-md-ubi-usb-sfp": ["nokia,xg-040g-md-ubi", "nokia,xg-040g-md-ubi-usb-sfp"],
    "h3c_hm2004-du": ["h3c,hm2004-du"],
}
FORMAL_AN7581_EXTRA = {
    "fiberhome_hg5382a": ["fiberhome,hg5382a"],
}
AN7583_RULES = {
    "nokia_xg-040g-mf": ["nokia,xg-040g-mf"],
    "nokia_xg-040g-mf-ubi": ["nokia,xg-040g-mf-ubi"],
}

DEVICE_RE = re.compile(r"^define\s+Device/(\S+)\s*$")
ENDEF_RE = re.compile(r"^endef\s*$")
SUPPORTED_RE = re.compile(r"^\s*SUPPORTED_DEVICES\s*\+=\s*(.*?)\s*$")
DTS_RE = re.compile(r"^\s*DEVICE_DTS\s*:=")


def find_blocks(lines):
    blocks = {}
    i = 0
    while i < len(lines):
        m = DEVICE_RE.match(lines[i])
        if m:
            name = m.group(1)
            j = i + 1
            while j < len(lines) and not ENDEF_RE.match(lines[j]):
                j += 1
            if j >= len(lines):
                raise SystemExit(f"设备块未闭合: {name}")
            blocks[name] = (i, j)
            i = j + 1
        else:
            i += 1
    return blocks


def block_tokens(lines, start, end):
    tokens = []
    lines_idx = []
    for idx in range(start, end):
        m = SUPPORTED_RE.match(lines[idx])
        if m:
            lines_idx.append(idx)
            tokens.extend(m.group(1).split())
    return tokens, lines_idx


def dedupe_blocks(lines):
    """把同一设备块内重复的 SUPPORTED_DEVICES token 合并去重（保持一行）。"""
    changed = False
    blocks = find_blocks(lines)
    for _dev, (start, end) in sorted(blocks.items(), key=lambda item: item[1][0], reverse=True):
        tokens, sup_idx = block_tokens(lines, start, end)
        if not sup_idx or len(tokens) == len(set(tokens)):
            continue
        unique = list(dict.fromkeys(tokens))
        anchor = sup_idx[0]
        indent = lines[anchor][: len(lines[anchor]) - len(lines[anchor].lstrip())]
        for idx in reversed(sup_idx[1:]):
            del lines[idx]
        lines[anchor] = f"{indent}SUPPORTED_DEVICES += {' '.join(unique)}\n"
        changed = True
    return lines, changed


def patch_file(path, rules):
    p = pathlib.Path(path)
    lines = p.read_text(encoding="utf-8").splitlines(keepends=True)
    lines, deduped = dedupe_blocks(lines)
    if deduped:
        p.write_text("".join(lines), encoding="utf-8")
    blocks = find_blocks(lines)
    inserts = []  # (after_index, new_line)
    added = {}
    for dev, required in rules.items():
        if dev not in blocks:
            raise SystemExit(f"{p}: 缺少设备定义 Device/{dev}")
        start, end = blocks[dev]
        existing, sup_idx = block_tokens(lines, start, end)
        missing = [tok for tok in required if tok not in existing]
        if not missing:
            continue
        if sup_idx:
            anchor = sup_idx[-1]
            indent = lines[anchor][: len(lines[anchor]) - len(lines[anchor].lstrip())]
        else:
            dts_idx = [i for i in range(start, end) if DTS_RE.match(lines[i])]
            if not dts_idx:
                raise SystemExit(f"{p}: Device/{dev} 缺少 DEVICE_DTS，无法定位插入点")
            anchor = dts_idx[0]
            indent = lines[anchor][: len(lines[anchor]) - len(lines[anchor].lstrip())]
        if not lines[anchor].endswith("\n"):
            # 极端情况：anchor 是文件最后一行且无换行；先补换行
            lines[anchor] = lines[anchor] + "\n"
            indent = "  "
        inserts.append((anchor, f"{indent}SUPPORTED_DEVICES += {' '.join(missing)}\n"))
        added[dev] = missing

    for anchor, new_line in sorted(inserts, key=lambda x: x[0], reverse=True):
        lines.insert(anchor + 1, new_line)

    if inserts:
        p.write_text("".join(lines), encoding="utf-8")

    # 校验：全部规则设备块的 SUPPORTED_DEVICES 都包含所需 compatible 名
    verify_lines = p.read_text(encoding="utf-8").splitlines()
    verify_blocks = find_blocks(verify_lines)
    total = 0
    for dev, required in rules.items():
        start, end = verify_blocks[dev]
        tokens, _ = block_tokens(verify_lines, start, end)
        missing = [tok for tok in required if tok not in tokens]
        if missing:
            raise SystemExit(f"{p}: Device/{dev} 仍缺少 SUPPORTED_DEVICES: {' '.join(missing)}")
        total += len(required)
    return added, deduped


def main():
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    formal = "--formal" in sys.argv[1:]
    if len(args) != 2:
        raise SystemExit("用法: patch-supported-devices.py <an7581.mk> <an7583.mk> [--formal]")
    an7581 = pathlib.Path(args[0])
    an7583 = pathlib.Path(args[1])

    rules1581 = dict(AN7581_RULES)
    if formal:
        rules1581.update(FORMAL_AN7581_EXTRA)

    for f in (an7581, an7583):
        if not f.is_file():
            raise SystemExit(f"缺少 image 定义文件: {f}")

    a1, d1 = patch_file(an7581, rules1581)
    a2, d2 = patch_file(an7583, AN7583_RULES)
    for f, added, deduped in ((an7581, a1, d1), (an7583, a2, d2)):
        if added:
            print(f"{f.name}: 补全 {len(added)} 个设备块 -> " +
                  ", ".join(f"{dev}(+{len(toks)})" for dev, toks in added.items()) +
                  ("；已清理重复项" if deduped else ""))
        elif deduped:
            print(f"{f.name}: 已清理 SUPPORTED_DEVICES 重复项")
        else:
            print(f"{f.name}: SUPPORTED_DEVICES 已完整，无需修改")
    print(f"supported_devices 校验通过（AN7581 {len(rules1581)} 个设备块 / "
          f"AN7583 {len(AN7583_RULES)} 个设备块）")


if __name__ == "__main__":
    main()
