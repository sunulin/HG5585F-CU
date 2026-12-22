"""2026-12-22 首版编译失败修复的回归测试。

run 50927553991 因 PassWall feed c64fa3fe 把 shadowsocks-rust 切到
OpenWrt main 的 include/rust-package.mk（强制 --offline，需 vendor/），
但包仍用不含 vendor 的上游源码 tarball，报
`error: no matching package named 'aes' found`。

守住：prepare.sh 2.4c 段的锚点、替换目标、幂等逻辑与全部校验项。
"""
import pathlib
import unittest

REPO = pathlib.Path(__file__).resolve().parents[1]


class PasswallRustFallbackTest(unittest.TestCase):
    def setUp(self):
        self.prepare = (REPO / "scripts" / "prepare.sh").read_text()

    def test_section_and_root_cause_documented(self):
        for kw in ("2.4c)", "c64fa3fe", "shadowsocks-rust",
                   "no matching package named", "--offline"):
            self.assertIn(kw, self.prepare)

    def test_targets_only_shadowsocks_rust(self):
        self.assertIn(
            'SS="$SRC/feeds/passwall_packages/shadowsocks-rust/Makefile"',
            self.prepare)
        # 只动这一个包：不 pin feed、不覆盖全局 rust-package.mk
        seg = self.prepare.split("2.4c)")[1].split("2.5a)")[0]
        for kw in ("git checkout", "feeds.conf", "rm -rf \"$SRC/include/rust-package.mk\""):
            self.assertNotIn(kw, seg)

    def test_replacement_anchor(self):
        self.assertIn('old_inc = "include $(RUST_MK_DIR)/rust-package.mk"', self.prepare)
        self.assertIn(
            'new_inc = "include $(TOPDIR)/feeds/packages/lang/rust/rust-package.mk"',
            self.prepare)
        self.assertIn("s.replace(old_inc, new_inc, 1)", self.prepare)

    def test_idempotent_skip(self):
        self.assertIn("if old_inc not in s and new_inc in s:", self.prepare)
        self.assertIn("已回退，跳过", self.prepare)

    def test_toplevel_rust_host_dep(self):
        # c64fa3fe 把 rust/host 缩进进了 else 分支，本固件上不生效
        self.assertIn("if not re.search(r'^PKG_BUILD_DEPENDS', s, re.M):", self.prepare)
        self.assertIn('"PKG_BUILD_PARALLEL:=1\\nPKG_BUILD_DEPENDS+=rust/host\\n"',
                      self.prepare)

    def test_validations(self):
        for kw in (
            "[ -f \"$SRC/feeds/packages/lang/rust/rust-package.mk\" ]",
            "grep -qF 'include $(TOPDIR)/feeds/packages/lang/rust/rust-package.mk'",
            "grep -q '^PKG_BUILD_DEPENDS+=rust/host'",
            "grep -qF 'include $(RUST_MK_DIR)/rust-package.mk'",
        ):
            self.assertIn(kw, self.prepare)

    def test_cu_custom_only(self):
        seg = self.prepare.split("2.4c)")[1].split("2.5a)")[0]
        self.assertIn('if [ "$CU_CUSTOM" = "1" ]; then', seg)


if __name__ == "__main__":
    unittest.main()
