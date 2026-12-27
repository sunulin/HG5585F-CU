"""主源码 git clone 的网络抖动重试防护回归测试（2026-12-27）。

背景：run 52078167074 的 step 9 里，runner 到 github.com:443 连接超时
133 秒后报 `fatal: ... Couldn't connect to server`，第一步主源码 clone
就终止了整轮编译，后续定制、配置与 Rust 工具链修复都没机会执行。
这是 runner 偶发网络故障，与仓库代码无关，重跑即可恢复；但为避免每次
抖动都白等一个编译周期，主源码 clone 改为 3 次重试。

守住：helper 定义、3 次循环、失败清理半成品目录、显式失败返回，
且主源码 clone 走 helper（不再裸调 git clone），同时 helper 内不用
`&&` 独立语句以免 `bash -e` 误触发。
"""
import pathlib
import unittest

REPO = pathlib.Path(__file__).resolve().parents[1]
PREPARE = REPO / "scripts" / "prepare.sh"
README = REPO / "README.md"


class CloneRetryTest(unittest.TestCase):
    def setUp(self):
        self.prepare = PREPARE.read_text()
        self.readme = README.read_text()

    def test_helper_defined_before_main_clone(self):
        self.assertIn("cu_git_clone_retry() {", self.prepare)
        self.assertIn('cu_git_clone_retry https://github.com/qwe-qaq/ponwrt.git "$SRC"',
                       self.prepare)
        self.assertLess(self.prepare.index("cu_git_clone_retry() {"),
                        self.prepare.index('cu_git_clone_retry https://github.com/qwe-qaq/ponwrt.git "$SRC"'),
                        "helper 必须定义在主源码 clone 调用之前")

    def test_main_clone_no_longer_bare(self):
        self.assertNotIn('git clone --depth 1 https://github.com/qwe-qaq/ponwrt.git "$SRC"',
                         self.prepare)

    def test_retry_loop_and_cleanup(self):
        self.assertIn("for i in 1 2 3; do", self.prepare)
        self.assertIn("if git clone --depth 1 \"$url\" \"$dst\"; then", self.prepare)
        self.assertIn("rm -rf \"$dst\"", self.prepare)
        self.assertIn("sleep 10", self.prepare)
        self.assertIn("::error::git clone 连续 3 次失败", self.prepare)

    def test_no_errexit_unsafe_and_lists_in_helper(self):
        body = self.prepare.split("cu_git_clone_retry() {", 1)[1].split("\n}", 1)[0]
        self.assertNotIn("&& rm -rf", body)
        self.assertNotIn("] && {", body)
        self.assertIn("if [ \"$i\" -lt 3 ]; then", body)

    def test_documentation_records_network_failure(self):
        self.assertIn("52078167074", self.readme)
        self.assertIn("重试", self.readme)


if __name__ == "__main__":
    unittest.main()
