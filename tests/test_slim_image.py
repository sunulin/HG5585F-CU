"""2026-12-27 体积控制回归测试。

背景：CU 机型 UBI 的 fit 卷只有 97.1 MiB（802 LEB），而 12-22/12-23 两版
FIT data-size 已达 119.3 / 127.2 MiB，sysupgrade 反复失败（卷重建流程未生效）。
本轮把 OpenClash 整套（luci-app-openclash + 注入的 Mihomo 内核）与
AdGuardHome 双包移除，并把 squashfs 压缩块从默认 256 KiB 提到 1024 KiB，
目标把 data-size 压回 97.1 MiB 以内。

守住：三处配置一致、内核注入有默认关闭守卫、块大小不被 defconfig 重置、
且没有把用户明确要求的组件一起裁掉。
"""
import pathlib
import unittest

REPO = pathlib.Path(__file__).resolve().parents[1]

# 用户明确要求保留、且体积较大的组件（防止瘦身裁过头）
KEEP_PKGS = (
    "luci-app-passwall", "xray-core", "sing-box", "geoview",
    "smartdns", "mosdns", "lucky", "luci-app-lucky",
    "tailscale", "luci-app-tailscale", "vnt", "easytier",
    "zerotier", "wireguard-tools", "vhusbd-online",
)


class SlimImageTest(unittest.TestCase):
    def setUp(self):
        self.seed = (REPO / "extra" / "seed-cu.config").read_text()
        self.workflow = (
            REPO / ".github" / "workflows" / "build-hg5585f-cu.yml"
        ).read_text()
        self.prepare = (REPO / "scripts" / "prepare.sh").read_text()

    def _extra_required_line(self):
        return next(
            l for l in self.workflow.splitlines() if "EXTRA_REQUIRED_PKGS:" in l
        )

    def _config_lines(self):
        """只看真正生效的非注释配置行，避免注释里的「如需恢复」示例干扰。"""
        return [
            l.strip() for l in self.seed.splitlines()
            if l.strip().startswith("CONFIG_PACKAGE_") and not l.lstrip().startswith("#")
        ]

    def test_openclash_removed_everywhere(self):
        self.assertNotIn("CONFIG_PACKAGE_luci-app-openclash=y", self._config_lines())
        self.assertNotIn("luci-app-openclash", self._extra_required_line())
        # 末尾通用关键包校验循环里不能再有同名项
        check_loop = self.prepare.split("严格校验：用户要求的包必须全部入选", 1)[1]
        self.assertNotIn("luci-app-openclash", check_loop.split("done", 1)[0])
        # overlay 目录不再预建 openclash/core
        self.assertNotIn('mkdir -p "$OVL/etc/uci-defaults" "$OVL/etc/openclash/core"',
                         self.prepare)

    def test_mihomo_injection_guarded(self):
        # 注入逻辑仍在（可恢复），但默认关闭且带一致性校验
        self.assertIn('"${INCLUDE_OPENCLASH:-0}" = "1"', self.prepare)
        self.assertIn("install -m 0755 /tmp/mihomo", self.prepare)
        self.assertIn("跳过 Mihomo 内核注入", self.prepare)
        self.assertIn("仍存在 clash_meta，体积控制失效", self.prepare)

    def test_adguardhome_removed(self):
        cfg = self._config_lines()
        line = self._extra_required_line()
        for p in ("adguardhome", "luci-app-adguardhome"):
            self.assertNotIn("CONFIG_PACKAGE_%s=y" % p, cfg)
            self.assertNotIn(p, line)
        # 反向断言并未恢复（否则等于推翻 12-22 的决定，且语义混乱）
        self.assertNotIn(
            "^CONFIG_PACKAGE_(luci-app-wol|luci-app-nlbwmon|adguardhome|",
            self.prepare,
        )

    def test_squashfs_block_size_1024(self):
        self.assertIn('echo "CONFIG_TARGET_SQUASHFS_BLOCK_SIZE=1024"', self.prepare)
        self.assertIn("grep -q '^CONFIG_TARGET_SQUASHFS_BLOCK_SIZE=1024$' .config",
                      self.prepare)
        self.assertIn("squashfs 块大小被 defconfig 重置", self.prepare)
        # 校验必须发生在 make defconfig 之后
        self.assertLess(self.prepare.index("make defconfig"),
                        self.prepare.index("squashfs 块大小被 defconfig 重置"))

    def test_required_components_kept(self):
        # smartdns 由 prepare.sh 末尾通用关键包校验循环守，不在 EXTRA_REQUIRED_PKGS
        extra = set(self._extra_required_line().split('"')[1].split())
        for p in set(KEEP_PKGS) - {"smartdns"}:
            self.assertIn(p, extra, "瘦身时误删了 %s" % p)
        for p in KEEP_PKGS:
            self.assertIn("CONFIG_PACKAGE_%s=y" % p, self.seed,
                          "seed 缺少 %s" % p)
        self.assertIn("smartdns luci-app-smartdns", self.prepare)

    def test_v2ray_plugin_disabled(self):
        """第二阶段瘦身：PassWall 默认带出的 v2ray-plugin 必须被显式关闭并被守住。"""
        # seed 用 OpenWrt 标准的 "is not set" 覆盖 aarch64 下的 default y
        self.assertIn(
            "# CONFIG_PACKAGE_luci-app-passwall_INCLUDE_V2ray_Plugin is not set",
            self.seed,
        )
        # defconfig 后要有读回校验，且校验确实发生在 make defconfig 之后
        self.assertIn("PassWall v2ray-plugin 关闭项被 defconfig 重置", self.prepare)
        self.assertLess(
            self.prepare.index("make defconfig"),
            self.prepare.index("PassWall v2ray-plugin 关闭项被 defconfig 重置"),
        )
        # 不能把它列进「用户要求的包」校验清单
        self.assertNotIn("v2ray-plugin", self._extra_required_line())
        check_loop = self.prepare.split("严格校验：用户要求的包必须全部入选", 1)[1]
        self.assertNotIn("v2ray-plugin", check_loop.split("done", 1)[0])
        # Xray / SingBox / geoview 等仍保留，别把节点能力一起裁掉
        for p in ("xray-core", "sing-box", "geoview"):
            self.assertIn("CONFIG_PACKAGE_%s=y" % p, self.seed)

    def test_documentation_records_slim(self):
        readme = (REPO / "README.md").read_text()
        self.assertIn("体积控制", readme)
        self.assertIn("97.1 MiB", readme)
        self.assertIn("v2ray-plugin", readme)
        self.assertIn("4.64 MiB", readme)


if __name__ == "__main__":
    unittest.main()
