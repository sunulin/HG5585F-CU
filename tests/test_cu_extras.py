"""2026-12-22 补齐常用插件的接入回归测试。

用户列出的清单中原有 9 项已具备，本次补齐 4 组 / 8 个包：
  wireguard-tools / kmod-wireguard / luci-proto-wireguard
  mosdns / lucky / luci-app-lucky / adguardhome / luci-app-adguardhome
守住：四处一致、Lucky feed 加入 DEAD_FEEDS、AdGuard Home 反向断言解除。

2026-12-27 体积控制：adguardhome / luci-app-adguardhome 因与 smartdns/mosdns
重复占 53 端口、且固件超出 CU 机型 fit 卷，从正向选中里移除（反向断言未恢复）。
剩余 6 项继续由本文件守；移除项与 squashfs 块大小由 tests/test_slim_image.py 守。
"""
import pathlib
import unittest

REPO = pathlib.Path(__file__).resolve().parents[1]

NEW_PKGS = (
    "wireguard-tools", "kmod-wireguard", "luci-proto-wireguard",
    "mosdns", "lucky", "luci-app-lucky",
    # adguardhome / luci-app-adguardhome 于 2026-12-27 按体积控制移除
)

ALREADY_PKGS = (
    "zerotier", "smartdns", "p910nd", "ttyd", "luci-app-passwall",
    "vnt", "easytier", "vhusbd-online", "appfilter",
)


class CuExtrasTest(unittest.TestCase):
    def setUp(self):
        self.seed = (REPO / "extra" / "seed-cu.config").read_text()
        self.workflow = (
            REPO / ".github" / "workflows" / "build-hg5585f-cu.yml"
        ).read_text()
        self.prepare = (REPO / "scripts" / "prepare.sh").read_text()

    def test_seed_has_new_packages(self):
        for p in NEW_PKGS:
            self.assertIn("CONFIG_PACKAGE_%s=y" % p, self.seed)

    def test_workflow_validates_new_packages(self):
        line = next(l for l in self.workflow.splitlines() if "EXTRA_REQUIRED_PKGS:" in l)
        for p in NEW_PKGS:
            self.assertIn(p, line)

    def test_already_present_packages_not_removed(self):
        # 已有 9 项不能在补齐过程中被误删。EXTRA_REQUIRED_PKGS 只覆盖 CU 新增包，
        # smartdns / p910nd / appfilter 走 prepare.sh 末尾的通用关键包校验循环。
        line = next(l for l in self.workflow.splitlines() if "EXTRA_REQUIRED_PKGS:" in l)
        for p in ("zerotier", "ttyd", "vnt", "easytier", "vhusbd-online"):
            self.assertIn(p, line)
        for p in ("CONFIG_PACKAGE_smartdns=y", "CONFIG_PACKAGE_p910nd=y",
                  "CONFIG_PACKAGE_appfilter=y", "CONFIG_PACKAGE_luci-app-passwall=y",
                  "CONFIG_PACKAGE_zerotier=y", "CONFIG_PACKAGE_vnt=y",
                  "CONFIG_PACKAGE_easytier=y", "CONFIG_PACKAGE_ttyd=y"):
            self.assertIn(p, self.seed)
        for p in ("smartdns", "p910nd", "appfilter"):
            self.assertIn(p, self.prepare)

    def test_lucky_feed_is_cu_only_and_dead_repo(self):
        self.assertIn(
            "src-git lucky https://github.com/gdy666/luci-app-lucky.git;main",
            self.prepare,
        )
        self.assertIn("Lucky feed 写入失败", self.prepare)
        # 自建 feed 无在线 apk 仓库，必须置 CONFIG_FEED_lucky=m，否则 apk update 404
        dead = next(l for l in self.prepare.splitlines() if "DEAD_FEEDS=" in l)
        self.assertIn("lucky", dead)
        self.assertIn("Lucky feed 同理", self.prepare)

    def test_adguardhome_deny_assertion_removed(self):
        # 之前「用户要求不集成」的反向断言会与 seed 显式 =y 直接冲突
        self.assertNotIn(
            "^CONFIG_PACKAGE_(luci-app-wol|luci-app-nlbwmon|adguardhome|"
            "luci-app-adguardhome|luci-app-hd-idle)=y$",
            self.prepare,
        )
        self.assertIn("AdGuard Home 已于 2026-12-22 按用户要求恢复集成", self.prepare)
        # 其余禁止项仍保留
        self.assertIn("luci-app-hd-idle)=y$", self.prepare)

    def test_wireguard_needs_no_extra_feed(self):
        # wireguard-tools 与 kmod-wireguard 由 ponwrt 主仓库提供，只靠 seed 选中
        for feed in ("src-git wireguard", "src-git mosdns", "src-git adguardhome"):
            self.assertNotIn(feed, self.prepare)


if __name__ == "__main__":
    unittest.main()
