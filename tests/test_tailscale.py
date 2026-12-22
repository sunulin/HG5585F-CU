"""2026-12-22 恢复集成 Tailscale 的接入回归测试。

守住：seed 正向选中、EXTRA_REQUIRED_PKGS 正向校验、旧反向断言已解除、
immortalwrt/packages feed 存在（tailscale 1.106.4 的来源，无需自建 feed）、
README-UPSTREAM 移除清单同步更新。
"""
import pathlib
import unittest

REPO = pathlib.Path(__file__).resolve().parents[1]


class TailscaleTest(unittest.TestCase):
    def setUp(self):
        self.seed = (REPO / "extra" / "seed-cu.config").read_text()
        self.workflow = (
            REPO / ".github" / "workflows" / "build-hg5585f-cu.yml"
        ).read_text()
        self.prepare = (REPO / "scripts" / "prepare.sh").read_text()
        self.upstream = (REPO / "README-UPSTREAM.md").read_text()

    def test_seed_selects_only_main_package(self):
        self.assertIn("CONFIG_PACKAGE_tailscale=y", self.seed)
        # 官方 luci feed 无 luci-app-tailscale，不应误加
        self.assertNotIn("CONFIG_PACKAGE_luci-app-tailscale=y", self.seed)

    def test_workflow_validates_tailscale(self):
        line = next(
            l for l in self.workflow.splitlines() if "EXTRA_REQUIRED_PKGS:" in l
        )
        self.assertIn("tailscale", line)

    def test_deny_assert_removed(self):
        self.assertNotIn("tailscale 不应被选中", self.prepare)
        self.assertNotIn(
            "CONFIG_PACKAGE_(tailscale|luci-app-tailscale)", self.prepare
        )
        self.assertIn("恢复集成 Tailscale", self.prepare)

    def test_uses_existing_packages_feed(self):
        # tailscale 由 immortalwrt/packages 提供，无需新增自建 feed
        self.assertIn(
            "src-git packages https://github.com/immortalwrt/packages.git",
            self.prepare,
        )
        self.assertNotIn("src-git tailscale", self.prepare)

    def test_upstream_doc_synced(self):
        self.assertNotIn("ddnsto 远程访问、Tailscale", self.upstream)
        self.assertIn("不再属于「移除」项", self.upstream)
