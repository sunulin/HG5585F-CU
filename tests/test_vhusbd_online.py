"""VirtualHere USB Server 在线版的接入回归测试。

重点守住三条底线：
  1. 仓库/固件不得内嵌闭源 vhusbd 二进制（DMCA 风险）；
  2. 出厂默认禁用、不预置 7575 防火墙放行；
  3. seed / workflow / prepare.sh / 包定义四处一致。
"""
import pathlib
import unittest

REPO = pathlib.Path(__file__).resolve().parents[1]
PKG = REPO / "package" / "vhusbd-online"
FILES = PKG / "files"


class VhusbdOnlineTest(unittest.TestCase):
    def setUp(self):
        self.makefile = (PKG / "Makefile").read_text()
        self.downloader = (FILES / "vhusbd-online.sh").read_text()
        self.init = (FILES / "vhusbd.init").read_text()
        self.uci = (FILES / "vhusbd.config").read_text()
        self.seed = (REPO / "extra" / "seed-cu.config").read_text()
        self.workflow = (
            REPO / ".github" / "workflows" / "build-hg5585f-cu.yml"
        ).read_text()
        self.prepare = (REPO / "scripts" / "prepare.sh").read_text()

    def test_seed_selects_package(self):
        self.assertIn("CONFIG_PACKAGE_vhusbd-online=y", self.seed)

    def test_workflow_requires_package(self):
        self.assertIn("vhusbd-online", self.workflow)
        for line in self.workflow.splitlines():
            if "EXTRA_REQUIRED_PKGS:" in line:
                self.assertIn("vhusbd-online", line)

    def test_prepare_injects_package_in_cu_only(self):
        self.assertIn('if [ "$CU_CUSTOM" = "1" ]; then', self.prepare)
        self.assertIn('VH="vhusbd-online"', self.prepare)
        self.assertIn('cp -a "$REPO/package/$VH" "$SRC/package/$VH"', self.prepare)
        self.assertIn("vhusbd-online 不应内嵌大文件", self.prepare)
        self.assertIn("vhusbd-online 出厂默认应为禁用", self.prepare)

    def test_no_closed_source_binary_in_package(self):
        # 固件打包前 prepare.sh 也用同样的 100 KB 阈值做兜底
        big = [p for p in PKG.rglob("*") if p.is_file() and p.stat().st_size > 100 * 1024]
        self.assertEqual(big, [], f"包目录不应含大文件/二进制: {big}")
        self.assertIn("PKGARCH:=all", self.makefile)
        self.assertIn("PKG_LICENSE:=GPL-2.0-only", self.makefile)
        self.assertIn("Build/Compile", self.makefile)  # 空编译：不编源码
        self.assertNotIn("vhusbdarm64", self.makefile)

    def test_downloader_uses_official_url_and_arm64_mapping(self):
        self.assertIn(
            "https://www.virtualhere.com/sites/default/files/usbserver/vhusbd$arch",
            self.downloader,
        )
        self.assertIn("aarch64)  arch=arm64", self.downloader)
        # APK 固件的 wget 是 uclient-fetch，不支持 --no-check-certificate
        self.assertIn("command -v curl", self.downloader)
        self.assertIn("curl -kfsSL", self.downloader)
        self.assertNotIn("--no-check-certificate", self.downloader)
        self.assertIn('"$size" -lt 102400', self.downloader)  # 防错误页
        self.assertIn("/etc/init.d/vhusbd restart", self.downloader)

    def test_default_disabled_and_no_firewall_hole(self):
        self.assertIn("option enabled '0'", self.uci)
        self.assertIn("#!/bin/sh /etc/rc.common", self.init)
        self.assertIn("USE_PROCD=1", self.init)
        # 不预置 7575 放行：出厂防火墙保持默认 REJECT
        overlay = REPO / "config" / "overlay"
        for p in overlay.rglob("*"):
            if p.is_file() and "firewall" in p.name:
                self.assertNotIn("7575", p.read_text())
                self.assertNotIn("virtualhere", p.read_text().lower())
        self.assertNotIn("option dest_port '7575'", self.prepare)

    def test_install_files_are_complete(self):
        for name in ("vhusbd.conf", "vhusbd.config", "vhusbd.init", "vhusbd-online.sh"):
            self.assertTrue((FILES / name).is_file(), f"缺少 files/{name}")
        for name in ("vhusbd.conf", "vhusbd.config", "vhusbd.init", "vhusbd-online.sh"):
            self.assertIn(name, self.makefile)


if __name__ == "__main__":
    unittest.main()
