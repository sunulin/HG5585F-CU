"""2026-12-22 Tailscale 主包 + luci-app-tailscale 界面的接入回归测试。

守住：seed 正向选中主包与 LuCI 包、EXTRA_REQUIRED_PKGS 正向校验、
旧反向断言已解除、immortalwrt/packages feed 仍是主包来源、
第三方 luci-app 按单包仓库注入 package/（不写 src-git，避免同包名冲突）、
net/tailscale 自带 init.d/config 已让位、README-UPSTREAM 移除清单同步。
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

    def test_seed_selects_main_and_luci_package(self):
        self.assertIn("CONFIG_PACKAGE_tailscale=y", self.seed)
        self.assertIn("CONFIG_PACKAGE_luci-app-tailscale=y", self.seed)

    def test_workflow_validates_tailscale(self):
        line = next(
            l for l in self.workflow.splitlines() if "EXTRA_REQUIRED_PKGS:" in l
        )
        self.assertIn("tailscale", line)
        self.assertIn("luci-app-tailscale", line)

    def test_deny_assert_removed(self):
        self.assertNotIn("tailscale 不应被选中", self.prepare)
        self.assertNotIn(
            "CONFIG_PACKAGE_(tailscale|luci-app-tailscale)", self.prepare
        )
        self.assertIn("恢复集成 Tailscale", self.prepare)

    def test_main_package_still_from_packages_feed(self):
        # 主包仍由 immortalwrt/packages 提供，不新增 src-git tailscale feed
        self.assertIn(
            "src-git packages https://github.com/immortalwrt/packages.git",
            self.prepare,
        )
        self.assertNotIn("src-git tailscale", self.prepare)

    def test_luci_app_injected_as_package(self):
        # asvow 仓库根目录就是 Makefile（单包仓库），只能 clone 进 package/
        self.assertIn(
            "https://github.com/asvow/luci-app-tailscale.git", self.prepare
        )
        self.assertIn('TSL_TAG="v1.2.6"', self.prepare)
        self.assertIn(
            'TSL_SHA="534eb3f3acba24dac4e6fee9fa33049b004ef121"', self.prepare
        )
        self.assertIn('$SRC/package/luci-app-tailscale', self.prepare)
        self.assertIn("LUCI_DEPENDS:=+tailscale", self.prepare)

    def test_tailscale_init_config_conflict_removed(self):
        # 上游 README 第 1 步：让 net/tailscale 自带的 init.d/config 让位
        self.assertIn('TSMK="$SRC/feeds/packages/net/tailscale/Makefile"', self.prepare)
        self.assertIn("预期剔除 3 行 init.d/config 冲突项", self.prepare)
        self.assertIn("/etc/init.d/tailscale", self.prepare)
        self.assertIn("/etc/config/tailscale", self.prepare)

    def test_upstream_doc_synced(self):
        self.assertNotIn("ddnsto 远程访问、Tailscale", self.upstream)
        self.assertIn("不再属于「移除」项", self.upstream)
        self.assertIn("luci-app-tailscale", self.upstream)
