"""主树 Rust 工具链开关的回归测试（2026-12-27 第三次修复）。

背景：immortalwrt/packages 删除 lang/rust/ 后，packages feed 不再提供
rust/host；passwall feed 的 shadowsocks-rust 改走主树 include/rust-package.mk
（2.4c 段已覆盖 CARGO_PKG_ARGS 去掉 --offline）。但未启用
USE_RUST_TOOLCHAIN 时 tools/Makefile 不构建 tools/rust，
staging_dir/host/bin/cargo 不存在，run 52071354659 报
`.../host/bin/cargo: No such file or directory` (Error 127)。

守住：显式启用 CONFIG_USE_RUST_PREBUILT / CONFIG_USE_RUST_TOOLCHAIN，
关闭会连带编译 LLVM BPF / bindgen / cbindgen / corrosion 的 default y 项，
且校验发生在 make defconfig 之后。
"""
import pathlib
import unittest

REPO = pathlib.Path(__file__).resolve().parents[1]

TOOLCHAIN_ON = (
    "CONFIG_USE_RUST_PREBUILT=y",
    "CONFIG_USE_RUST_TOOLCHAIN=y",
)
EXTRA_OFF = (
    "CONFIG_KERNEL_RUST is not set",
    "CONFIG_BUILD_BINDGEN is not set",
    "CONFIG_USE_CBINDGEN is not set",
    "CONFIG_USE_CORROSION is not set",
    "CONFIG_RUST_PREFER_DYNAMIC is not set",
)


class RustToolchainTest(unittest.TestCase):
    def setUp(self):
        self.prepare = (REPO / "scripts" / "prepare.sh").read_text()
        self.readme = (REPO / "README.md").read_text()

    def test_toolchain_symbols_written(self):
        for sym in TOOLCHAIN_ON:
            self.assertIn('echo "%s"' % sym, self.prepare, "缺少 .config 符号 %s" % sym)
        for sym in EXTRA_OFF:
            self.assertIn('echo "# %s"' % sym, self.prepare,
                          "未关闭连带项 %s" % sym)

    def test_defconfig_validations_after_defconfig(self):
        for msg in ("Rust 工具链开关注入失败",
                    "预编译 Rust 工具链开关注入失败",
                    "BUILD_BINDGEN 未被关闭"):
            self.assertIn(msg, self.prepare)
            self.assertLess(self.prepare.index("make defconfig"),
                            self.prepare.index(msg),
                            "校验 %s 必须在 make defconfig 之后" % msg)
        self.assertIn("Rust 工具链：预编译 rustc/cargo 已启用", self.prepare)

    def test_forced_injection_after_defconfig(self):
        # Kconfig 会把这些由 depends/default 推导的符号清成隐藏 n，
        # 所以 defconfig 之后必须「先删旧值、再强制追加」。
        seg = self.prepare.split("make defconfig", 1)[1]
        self.assertIn("cat >> .config <<'RUSTCFG'", seg)
        self.assertIn("CONFIG_USE_RUST_TOOLCHAIN=y", seg)
        self.assertIn("sed -i \"/^CONFIG_${sym}=/d", seg)
        # choice 符号也写进种子，减少 config-check 的 out-of-sync 警告
        for sym in ("CONFIG_RUST_TOOLCHAINOPTS=y",
                    "CONFIG_RUST_TOOLCHAIN_PREBUILT=y"):
            self.assertIn('echo "%s"' % sym, self.prepare)

    def test_no_experimental_or_kernel_rust(self):
        # 不靠开 EXPERIMENTAL 或内核 Rust 来间接启用，避免引入一堆默认项
        self.assertNotIn("echo \"CONFIG_EXPERIMENTAL=y\"", self.prepare)
        self.assertNotIn("echo \"CONFIG_KERNEL_RUST=y\"", self.prepare)

    def test_documented(self):
        for kw in ("USE_RUST_PREBUILT", "52071354659", "cargo"):
            self.assertIn(kw, self.readme)


if __name__ == "__main__":
    unittest.main()
