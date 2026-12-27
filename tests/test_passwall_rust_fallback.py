"""PassWall shadowsocks-rust Rust 机制修复的回归测试。

历史脉络：
- run 50927553991 失败：PassWall feed c64fa3fe 把 shadowsocks-rust 切到
  OpenWrt main 的 include/rust-package.mk（CARGO_PKG_ARGS 强制 --offline，
  需 vendor/），但包仍用不含 vendor 的上游源码 tarball，报
  `error: no matching package named 'aes' found`。
- run 50978665736 成功：2.4c 段把 include 回退到 immortalwrt 旧
  feeds/packages/lang/rust/rust-package.mk（cargo 在线拉 crates）。
- run 52068862360 失败：immortalwrt/packages 上游 3a9f8b5d42 /
  ea985e8066 删除整个 lang/rust/ 目录，旧文件校验直接退出。
- 现行方案：不动 include 路径，只在该包 Makefile 覆盖
  CARGO_PKG_ARGS = --locked（去掉 --offline），让 cargo 在线拉 crates。

守住：2.4c 段的锚点、幂等逻辑、主树前置校验与全部落地断言。
"""
import pathlib
import unittest

REPO = pathlib.Path(__file__).resolve().parents[1]


class PasswallRustFallbackTest(unittest.TestCase):
    def setUp(self):
        self.prepare = (REPO / "scripts" / "prepare.sh").read_text()
        self.seg = self.prepare.split("2.4c)")[1].split("2.5a)")[0].split("2.4d)")[0]

    def test_section_and_root_cause_documented(self):
        for kw in ("2.4c)", "c64fa3fe", "shadowsocks-rust",
                   "no matching package named", "--offline",
                   "3a9f8b5d42", "ea985e8066", "52068862360"):
            self.assertIn(kw, self.prepare)

    def test_targets_only_shadowsocks_rust(self):
        self.assertIn(
            'SS="$SRC/feeds/passwall_packages/shadowsocks-rust/Makefile"',
            self.prepare)
        # 只动这一个包：不 pin feed、不覆盖全局 rust-package.mk、不删主树文件
        for kw in ("git checkout", "feeds.conf",
                   'rm -rf "$SRC/include/rust-package.mk"'):
            self.assertNotIn(kw, self.seg)

    def test_replacement_anchor(self):
        self.assertIn('anchor = "include $(RUST_MK_DIR)/rust-package.mk"', self.seg)
        self.assertIn('fix = "CARGO_PKG_ARGS = --locked"', self.seg)
        self.assertIn("s = s.replace(", self.seg)
        # 不再依赖已被上游删除的 immortalwrt 旧文件
        self.assertNotIn('[ -f "$SRC/feeds/packages/lang/rust/rust-package.mk" ]', self.seg)
        self.assertNotIn("include $(TOPDIR)/feeds/packages/lang/rust", self.seg)

    def test_idempotent_skip(self):
        self.assertIn("if fix in s:", self.seg)
        self.assertIn("已修复，跳过", self.seg)
        self.assertIn("feed 未使用 rust-package.mk，跳过", self.seg)

    def test_main_tree_prerequisite(self):
        self.assertIn('[ -f "$SRC/include/rust-package.mk" ]', self.seg)
        self.assertIn("主源码树缺少 include/rust-package.mk", self.seg)

    def test_validations(self):
        for kw in (
            "grep -qxF 'CARGO_PKG_ARGS = --locked'",
            "grep -qF 'include $(RUST_MK_DIR)/rust-package.mk'",
            "shadowsocks-rust 未覆盖 CARGO_PKG_ARGS",
            "shadowsocks-rust 的 rust-package.mk include 丢失",
        ):
            self.assertIn(kw, self.seg)

    def test_cu_custom_only(self):
        self.assertIn('if [ "$CU_CUSTOM" = "1" ]; then', self.seg)


if __name__ == "__main__":
    unittest.main()
