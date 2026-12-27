"""所有「无 vendor 的 Rust 包去掉 --offline」修复的回归测试。

主树 include/rust-package.mk 第 43 行
`CARGO_PKG_ARGS = $(if $(PKG_SKIP_DOWNLOAD),,--offline)` 强制离线，
要求源码自带 vendor/ + .cargo/config.toml。但两个 feed 包只用
Build/Prepare 从仓库里 cp Cargo.toml/Cargo.lock/src，没有 vendor：
- 2.4c) feeds/passwall_packages/shadowsocks-rust → 缺 `aes`（run 50927553991）
- 2.4d) feeds/onu/airoha-pon-daemons → 缺 `cmac`（run 52079838184）
两处都在 include 之后覆盖 `CARGO_PKG_ARGS = --locked`，只影响各自己那一个包。

守住：两段都存在、锚点正确、幂等、前置校验与落地断言齐全，
且不改全局 rust-package.mk、不动其他 Rust 包。
"""
import pathlib
import unittest

REPO = pathlib.Path(__file__).resolve().parents[1]

SECTIONS = (
    ("2.4c)", "2.4d)", 'SS="$SRC/feeds/passwall_packages/shadowsocks-rust/Makefile"',
     'anchor = "include $(RUST_MK_DIR)/rust-package.mk"',
     "shadowsocks-rust 未覆盖 CARGO_PKG_ARGS"),
    ("2.4d)", "2.5a)", 'PON="$SRC/feeds/onu/airoha-pon-daemons/Makefile"',
     'anchor = "include $(INCLUDE_DIR)/rust-package.mk"',
     "airoha-pon-daemons 未覆盖 CARGO_PKG_ARGS"),
)


class RustOfflinePackagesTest(unittest.TestCase):
    def setUp(self):
        self.prepare = (REPO / "scripts" / "prepare.sh").read_text()
        self.readme = (REPO / "README.md").read_text()

    def _seg(self, start, end):
        return self.prepare.split(start)[1].split(end)[0]

    def test_each_section_targets_one_package(self):
        for start, end, path, anchor, err in SECTIONS:
            seg = self._seg(start, end)
            self.assertIn(path, seg, start)
            self.assertIn(anchor, seg, start)
            self.assertIn('fix = "CARGO_PKG_ARGS = --locked"', seg, start)
            self.assertIn("s = s.replace(", seg, start)
            self.assertIn("if fix in s:", seg, start)
            self.assertIn("已修复，跳过", seg, start)
            self.assertIn("feed 未使用 rust-package.mk，跳过", seg, start)
            self.assertIn('[ -f "$SRC/include/rust-package.mk" ]', seg, start)
            self.assertIn("主源码树缺少 include/rust-package.mk", seg, start)
            self.assertIn("grep -qxF 'CARGO_PKG_ARGS = --locked'", seg, start)
            self.assertIn(err, seg, start)
            self.assertIn('if [ "$CU_CUSTOM" = "1" ]; then', seg, start)
            # 不动全局机制、不 pin feed、不删主树文件
            for kw in ("git checkout", "feeds.conf",
                       'rm -rf "$SRC/include/rust-package.mk"',
                       'sed -i .*rust-package.mk'):
                self.assertNotIn(kw, seg, start)

    def test_2_4d_documented_root_cause(self):
        seg = self._seg("2.4d)", "2.5a)")
        for kw in ("52079838184", "cmac", "airoha-pon-daemons",
                   "vendor/", "PKG_SKIP_DOWNLOAD", "airoha-ponctl"):
            self.assertIn(kw, seg)
        self.assertIn("52079838184", self.readme)
        self.assertIn("cmac", self.readme)

    def test_sections_are_ordered_and_distinct(self):
        self.assertLess(self.prepare.index("2.4c)"), self.prepare.index("2.4d)"))
        self.assertLess(self.prepare.index("2.4d)"), self.prepare.index("2.5a)"))
        # 两个包各只出现一次赋值目标，避免误合并成一段
        self.assertEqual(self.prepare.count('PON="$SRC/feeds/onu/airoha-pon-daemons/Makefile"'), 1)

    def test_ccache_saved_even_on_failed_build(self):
        wf = (REPO / ".github" / "workflows" / "build-hg5585f-cu.yml").read_text()
        seg = wf.split("- name: 保存 ccache", 1)[1].split("- name:", 1)[0]
        self.assertIn("if: always()", seg)
        self.assertNotIn("if: success()", seg)


if __name__ == "__main__":
    unittest.main()
