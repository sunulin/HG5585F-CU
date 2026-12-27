"""2026-12-27 出厂无线默认值回归测试。

用户要求 CU 定制版出厂 SSID 'Hg100'、WPA2 密码 '1%2-3+4×5'（原为机型名
HG5585F-CU + 八个 8，由首启脚本 /etc/uci-defaults/99-wifi 生成）。
守住：只对 hg5585f-cu 生效、密码里的 % / + / U+00D7 乘号不被 sed 或 shell
误解释、落地后有校验、其他机型默认值不变。
"""
import pathlib
import unittest

REPO = pathlib.Path(__file__).resolve().parents[1]

CU_SSID = "Hg100"
CU_KEY = "1%2-3+4×5"


class WifiDefaultsTest(unittest.TestCase):
    def setUp(self):
        self.prepare = (REPO / "scripts" / "prepare.sh").read_text(encoding="utf-8")

    def test_cu_defaults_present(self):
        self.assertIn("SSID='%s'" % CU_SSID, self.prepare)
        self.assertIn("WIFI_KEY='%s'" % CU_KEY, self.prepare)

    def test_only_cu_model_changed(self):
        self.assertIn('if [ "$MODEL" = "hg5585f-cu" ]; then', self.prepare)
        # 其他机型仍走「机型名大写 + 八个 8」
        self.assertIn("tr '[:lower:]' '[:upper:]'", self.prepare)
        self.assertIn("WIFI_KEY='88888888'", self.prepare)
        head = self.prepare.split("# 3.3 WiFi", 1)[1].split("# 3.4", 1)[0]
        self.assertGreater(head.index('if [ "$MODEL" = "hg5585f-cu" ]; then'),
                            head.index("hg5585f-*|h3c_hm2004-du"))

    def test_placeholder_literal_replacement(self):
        # 密码含 sed 替换串元字符（%、+、多字节 UTF-8），必须走 Python 字面替换
        self.assertIn("python3 - \"$OVL/etc/uci-defaults/99-wifi\" \"$SSID\" \"$WIFI_KEY\"",
                      self.prepare)
        self.assertIn('s.replace("__SSID__", ssid).replace("__WIFI_KEY__", key)',
                      self.prepare)
        self.assertIn('p.write_text(s, encoding="utf-8")', self.prepare)
        # 生成脚本里用变量，不再写死八个 8
        seg = self.prepare.split("cat > \"$OVL/etc/uci-defaults/99-wifi\" <<'WIFI'", 1)[1]
        seg = seg.split("\nWIFI\n", 1)[0]
        self.assertIn('uci -q set "wireless.$s.key=$WIFI_KEY"', seg)
        self.assertIn("option key '__WIFI_KEY__'", seg)
        self.assertNotIn("key=88888888", seg)
        self.assertNotIn("option key '88888888'", seg)

    def test_landing_validation(self):
        self.assertIn('grep -q "^SSID=\'${SSID}\'$"', self.prepare)
        self.assertIn('grep -qF "WIFI_KEY=\'${WIFI_KEY}\'"', self.prepare)
        self.assertIn("::error::99-wifi 无线密码落地校验失败", self.prepare)

    def test_key_charset_and_length(self):
        # U+00D7 乘号不是字母 x；UTF-8 两字节 c3 97；WPA2 PSK 需 8~63 字符
        self.assertEqual(ord(CU_KEY[7]), 0x00D7)
        raw = CU_KEY.encode("utf-8")
        self.assertEqual(raw[7:9], b"\xc3\x97")  # 前 7 个 ASCII 之后的乘号两字节
        self.assertTrue(8 <= len(CU_KEY) <= 63)
        self.assertEqual(len(raw), 10)

    def test_documentation_records_defaults(self):
        readme = (REPO / "README.md").read_text(encoding="utf-8")
        self.assertIn("Hg100", readme)
        self.assertIn("99-wifi", readme)


if __name__ == "__main__":
    unittest.main()
