#!/usr/bin/env python3
"""mesh 工具（mesh/mesh.py、mesh/meshcore.py）的測試。

金鑰在暫存目錄用 ssh-keygen 現產，不讀真實的 ~/.ssh 或登記表。
結束碼：0 全部通過；1 有斷言失敗；2 無法執行（缺 ssh／ssh-keygen）。
"""
from __future__ import annotations

import contextlib
import copy
import io
import json
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(REPO / "mesh"))
import mesh  # noqa: E402
import meshcore as mc  # noqa: E402

KEYS: dict[str, str] = {}
WORK = Path(tempfile.mkdtemp(prefix="mesh-test-"))


def keygen(name: str, bits: int, kind: str = "rsa") -> str:
    path = WORK / "keys" / name
    path.parent.mkdir(exist_ok=True)
    args = ["-t", kind] + (["-b", str(bits)] if kind == "rsa" else [])
    subprocess.run(["ssh-keygen", "-q", *args, "-N", "", "-C", name, "-f", str(path)], check=True)
    return path.with_suffix(".pub").read_text().strip()


def entry(pub: str, state: str = "current", comment: str | None = None) -> dict:
    return mesh.key_entry(pub, state, comment)


def registry() -> dict:
    def machine(os_name: str, user: str, mid: str, lan: str | None, status: str = "active") -> dict:
        return {"status": status, "os": os_name, "user": user, "host_key_alias": f"mesh-{mid}",
                "addresses": {"tailscale": mid, "tailscale_v4": f"100.64.0.{len(mid)}",
                              "tailscale_v6": None, "lan": lan},
                "authorized_keys_file": "~/.ssh/authorized_keys", "hardened": None,
                "user_keys": [], "host_keys": []}
    reg = {"schema": 1, "revision": 5, "updated": "2026-12-10",
           "policy": {"kex_algorithms": ["mlkem768x25519-sha256"], "host_key_algorithms": ["rsa-sha2-512"],
                      "pubkey_accepted_algorithms": ["rsa-sha2-512"],
                      "user_key": {"type": "rsa", "bits": 4096, "passphrase": False},
                      "password_authentication": False,
                      "allowed_sources": ["192.0.2.0/24", "100.64.0.0/10"]},
           "machines": {"mac": machine("macos", "alice", "mac", "Alices-Mac.local"),
                        "win": machine("windows", "bob", "win", "192.0.2.73"),
                        "old": machine("arch", "carol", "old", None, "retired"),
                        "new": machine("arch", "dave", "new", None, "rebuilding")}}
    m = reg["machines"]
    m["mac"]["user_keys"] = [entry(KEYS["mac_user"], comment="mac-1")]
    m["mac"]["host_keys"] = [entry(KEYS["mac_host"])]
    m["win"]["user_keys"] = [entry(KEYS["win_user"], comment="win-1")]
    m["win"]["host_keys"] = [entry(KEYS["win_host"])]
    m["old"]["user_keys"] = [entry(KEYS["old_user"], "retired", "old-1")]
    mc.validate(reg)
    return reg


def ssh_dir(config: str = "", authorized: str = "", known_hosts: str = "") -> Path:
    d = Path(tempfile.mkdtemp(dir=WORK))
    for name, text in (("config", config), ("authorized_keys", authorized), ("known_hosts", known_hosts)):
        if text:
            (d / name).write_text(text)
    priv = WORK / "keys" / "mac_user"
    shutil.copy(priv, d / "id_rsa4096_mac_1")
    shutil.copy(priv.with_suffix(".pub"), d / "id_rsa4096_mac_1.pub")
    return d


def quiet(fn, *args, **kwargs):
    with contextlib.redirect_stdout(io.StringIO()):
        return fn(*args, **kwargs)


class Validate(unittest.TestCase):
    def test_accepts_registry(self):
        mc.validate(registry())

    def assert_rejected(self, reg: dict, needle: str):
        with self.assertRaises(mc.MeshError) as cm:
            mc.validate(reg)
        self.assertIn(needle, str(cm.exception))

    def test_fingerprint_must_match_key(self):
        reg = registry()
        reg["machines"]["win"]["user_keys"][0]["fingerprint"] = reg["machines"]["mac"]["user_keys"][0]["fingerprint"]
        self.assert_rejected(reg, "不符")

    def test_rejects_ed25519_and_short_rsa(self):
        reg = registry()
        reg["machines"]["win"]["user_keys"] = [entry(KEYS["ed25519"])]
        self.assert_rejected(reg, "不是 ssh-rsa")
        reg = registry()
        reg["machines"]["win"]["user_keys"] = [entry(KEYS["rsa2048"])]
        self.assert_rejected(reg, "低於 4096")

    def test_rejects_duplicate_key_and_two_current(self):
        reg = registry()
        reg["machines"]["win"]["user_keys"] = [entry(KEYS["mac_user"])]
        self.assert_rejected(reg, "已出現在")
        reg = registry()
        reg["machines"]["win"]["user_keys"].append(entry(KEYS["next_user"]))
        self.assert_rejected(reg, "最多一把 current")
        reg = registry()
        reg["machines"]["win"]["user_keys"] = [entry(KEYS["win_user"], "next")]
        self.assert_rejected(reg, "有 next 卻沒有 current")

    def test_active_needs_current_keys_and_alias(self):
        reg = registry()
        reg["machines"]["win"]["host_keys"] = []
        self.assert_rejected(reg, "必須有 current")
        reg = registry()
        reg["machines"]["win"]["host_key_alias"] = "win"
        self.assert_rejected(reg, "mesh-win")


class Render(unittest.TestCase):
    def test_conf_has_only_active_peers(self):
        reg = registry()
        reg["machines"]["mac"]["user_keys"].append(entry(KEYS["next_user"], "next", "mac-2"))
        text = mc.render_conf(reg, "win", [Path("/k/current"), Path("/k/next")], Path("/k/known_hosts.mesh"))
        hosts = [line.split()[1] for line in text.splitlines() if line.startswith("Host ")]
        self.assertEqual(hosts, ["mac", "mac-lan"])
        self.assertLess(text.index("/k/current"), text.index("/k/next"))
        lan = text[text.index("Host mac-lan"):]
        self.assertIn("HostName Alices-Mac.local", lan)
        self.assertIn("AddressFamily inet", lan)
        self.assertNotIn("AddressFamily", text[:text.index("Host mac-lan")])

    def test_known_hosts_pins_live_keys_and_revokes(self):
        reg = registry()
        reg["machines"]["old"]["host_keys"] = [entry(KEYS["old_host"], "retired")]
        reg["machines"]["old"]["status"] = "revoked"
        text = mc.render_known_hosts(reg, "mac")
        self.assertIn(f"mesh-win {KEYS['win_host'].split(' ')[0]} {KEYS['win_host'].split()[1]}", text)
        self.assertIn(f"@revoked * ssh-rsa {KEYS['old_host'].split()[1]}", text)
        self.assertNotIn(KEYS["mac_host"].split()[1], text)

    def test_authorized_migrates_and_keeps_unmanaged(self):
        reg = registry()
        old = "\n".join([KEYS["win_user"], KEYS["ed25519"], KEYS["old_user"], KEYS["mac_user"]]) + "\n"
        new = mc.render_authorized(reg, "mac", old)
        lines = new.splitlines()
        self.assertTrue(lines[0].startswith(mc.BEGIN))
        block = lines[:lines.index(mc.END) + 1]
        self.assertEqual(len([x for x in block if mc.key_in_line(x)]), 1)
        self.assertIn('from="192.0.2.0/24,100.64.0.0/10" ssh-rsa', block[1])
        self.assertTrue(block[1].endswith("mesh:win:win-1"))
        rest = "\n".join(lines[len(block):])
        self.assertIn(KEYS["ed25519"], rest)
        self.assertIn(KEYS["mac_user"], rest)
        self.assertNotIn(KEYS["old_user"].split()[1], new)
        self.assertEqual(new.count(KEYS["win_user"].split()[1]), 1)
        self.assertEqual(mc.render_authorized(reg, "mac", new), new)

    def test_authorized_rejects_broken_block(self):
        with self.assertRaises(mc.MeshError):
            mc.render_authorized(registry(), "mac", f"{mc.BEGIN}\nssh-rsa AAAA x\n")

    def test_config_migration(self):
        old = ("KexAlgorithms ^mlkem768x25519-sha256\n\nInclude ~/.orbstack/ssh/config\n\n\n"
               "# mesh peer: Windows\nHost win\n    HostName 192.0.2.1\n\n"
               "Host win-lan\n    HostName 192.0.2.73\n\n# keep me\nHost github.com\n    User git\n\n"
               "Host old\n    HostName 192.0.2.9\n")
        new = mc.render_config(old, "~/.ssh/mesh.conf", {"win", "win-lan", "old", "old-lan"})
        self.assertTrue(new.startswith(f"{mc.BEGIN}\nInclude ~/.ssh/mesh.conf\n{mc.END}\n\nKexAlgorithms"))
        for gone in ("Host win", "mesh peer", "Host old", "192.0.2."):
            self.assertNotIn(gone, new)
        self.assertIn("# keep me\nHost github.com\n    User git\n", new)
        self.assertEqual(mc.render_config(new, "~/.ssh/mesh.conf", {"win"}), new)

    def test_config_refuses_mixed_host_line(self):
        with self.assertRaises(mc.MeshError):
            mc.render_config("Host win other\n  User x\n", "i", {"win"})

    def test_crlf_is_kept(self):
        new = mc.render_config("Host a\r\n  User x\r\n", "i", set())
        self.assertNotIn("\n", new.replace("\r\n", ""))

    def test_strip_known_hosts(self):
        old = (f"github.com {KEYS['ed25519']}\nmesh-win,192.0.2.73 {KEYS['win_host']}\n"
               f"@revoked mesh-old {KEYS['old_user']}\n")
        new = mc.strip_known_hosts(old, {"mesh-win", "mesh-old"})
        self.assertEqual(new, f"github.com {KEYS['ed25519']}\n")


class Apply(unittest.TestCase):
    def test_apply_end_to_end_and_idempotent(self):
        reg = registry()
        d = ssh_dir(config="Host win\n    HostName 192.0.2.1\n", authorized=KEYS["win_user"] + "\n",
                    known_hosts=f"mesh-win {KEYS['win_host']}\n")
        ak = d / "authorized_keys"
        self.assertTrue(quiet(mc.apply, reg, "mac", d, ak, yes=True, verbose=False, now="T"))
        self.assertTrue((d / "archive" / "config.T").exists())
        self.assertEqual(json.loads((d / "mesh-state.json").read_text())["applied_revision"], 5)
        self.assertEqual(mc.plan(reg, "mac", d, ak), {})
        self.assertFalse(quiet(mc.apply, reg, "mac", d, ak, yes=True, verbose=False))
        out = subprocess.run(["ssh", "-G", "-F", str(d / "config"), "win-lan"], capture_output=True, text=True)
        self.assertIn("hostkeyalias mesh-win", out.stdout)
        self.assertIn("userknownhostsfile", out.stdout)

    def test_refuses_older_revision(self):
        reg = registry()
        d = ssh_dir()
        mc.write_state(d, "mac", 9)
        with self.assertRaises(mc.MeshError):
            quiet(mc.apply, reg, "mac", d, d / "authorized_keys", yes=True, verbose=False)

    def test_failed_check_restores_files(self):
        reg = registry()
        d = ssh_dir(config="Host github.com\n    User git\n")
        before = (d / "config").read_text()
        orig = mc.check_written
        mc.check_written = lambda *a: (_ for _ in ()).throw(mc.MeshError("boom"))
        try:
            with self.assertRaises(mc.MeshError), contextlib.redirect_stderr(io.StringIO()):
                quiet(mc.apply, reg, "mac", d, d / "authorized_keys", yes=True, verbose=False)
        finally:
            mc.check_written = orig
        self.assertEqual((d / "config").read_text(), before)
        self.assertFalse((d / "mesh.conf").exists())
        self.assertFalse((d / "mesh-state.json").exists())

    def test_missing_private_key_is_an_error(self):
        d = ssh_dir()
        (d / "id_rsa4096_mac_1").unlink()
        with self.assertRaises(mc.MeshError):
            mc.plan(registry(), "mac", d, d / "authorized_keys")


class Mutate(unittest.TestCase):
    """修改類指令：登記表讀寫與 git 換成記憶體版本。"""

    def setUp(self):
        self.store = {"reg": registry()}
        self.saved = (mc.load_registry, mc.save_registry, mesh.git)
        mc.load_registry = lambda: copy.deepcopy(self.store["reg"])
        mc.save_registry = lambda reg: self.store.update(reg=reg)
        self.git_calls: list[tuple] = []
        mesh.git = lambda *a, **k: self.git_calls.append(a) or subprocess.CompletedProcess(a, 0, b"", b"")

    def tearDown(self):
        mc.load_registry, mc.save_registry, mesh.git = self.saved

    def run_cli(self, *argv: str) -> int:
        with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
            return mesh.main(["--self", "mac", *argv, "--yes", "--no-pull"])

    def test_set_bumps_revision_and_commits(self):
        self.assertEqual(self.run_cli("set", "win", "lan=192.0.2.80", "hardened=2026-12-11"), 0)
        reg = self.store["reg"]
        self.assertEqual(reg["revision"], 6)
        self.assertEqual(reg["machines"]["win"]["addresses"]["lan"], "192.0.2.80")
        self.assertEqual(reg["machines"]["win"]["hardened"], "2026-12-11")
        self.assertTrue(any(c[0] == "commit" for c in self.git_calls))

    def test_set_rejects_unknown_field_and_bad_policy(self):
        self.assertEqual(self.run_cli("set", "win", "status=active"), 1)
        self.assertEqual(self.run_cli("set", "policy", "allowed_sources=not-a-cidr"), 1)
        self.assertEqual(self.store["reg"]["revision"], 5)

    def test_revoke_retires_every_key(self):
        self.assertEqual(self.run_cli("revoke", "win"), 0)
        win = self.store["reg"]["machines"]["win"]
        self.assertEqual(win["status"], "revoked")
        self.assertEqual({k["state"] for kind in mc.MIN_BITS for k in win[kind]}, {"retired"})
        self.assertIn("@revoked *", mc.render_known_hosts(self.store["reg"], "mac"))

    def test_rotate_host_key(self):
        pub = WORK / "keys" / "next_host.pub"
        self.assertEqual(self.run_cli("rotate", "start", "--host", "--pub", str(pub)), 0)
        keys = self.store["reg"]["machines"]["mac"]["host_keys"]
        self.assertEqual([k["state"] for k in keys], ["current", "next"])
        self.assertEqual(self.run_cli("rotate", "start", "--host", "--pub", str(pub)), 1)
        self.assertEqual(self.run_cli("rotate", "finish", "--host"), 0)
        keys = self.store["reg"]["machines"]["mac"]["host_keys"]
        self.assertEqual([k["state"] for k in keys], ["retired", "current"])
        self.assertEqual(self.store["reg"]["revision"], 7)

    def test_dirty_registry_blocks_changes(self):
        mesh.git = lambda *a, **k: subprocess.CompletedProcess(a, 0, b" M mesh/mesh.json.age\n", b"")
        self.assertEqual(self.run_cli("retire", "win"), 1)
        self.assertEqual(self.store["reg"]["revision"], 5)



def fake_dump(conf: str) -> str:
    """把 drop-in 轉成 sshd -T 的格式（OpenSSH 10.6 實測）：AllowUsers 每個樣式一行。"""
    out = []
    for line in conf.splitlines():
        if not line.strip() or line.startswith("#"):
            continue
        key, _, value = line.partition(" ")
        values = value.split() if key == "AllowUsers" else [value]
        out += [f"{key} {v}" for v in values]
    return "\n".join(out) + "\n"


class Harden(Mutate):
    """harden：sudo 換成在暫存目錄操作 drop-in 的假版本。"""

    def setUp(self):
        super().setUp()
        self.dir = Path(tempfile.mkdtemp(dir=WORK))
        self.saved_h = (mesh.DROPIN, mesh.SSH_DIR, mesh.sudo, mesh.sshd_binary, mc.local_os)
        mesh.DROPIN = self.dir / "10-mesh-hardening.conf"
        mesh.SSH_DIR = self.dir / "ssh"
        mesh.sshd_binary = lambda: "sshd"
        mc.local_os = lambda: "arch"
        self.sudo_calls: list[tuple] = []
        self.sshd_t_rc = 0
        self.dump_override: str | None = None
        mesh.sudo = self.fake_sudo

    def tearDown(self):
        mesh.DROPIN, mesh.SSH_DIR, mesh.sudo, mesh.sshd_binary, mc.local_os = self.saved_h
        super().tearDown()

    def fake_sudo(self, *cmd, check=True):
        self.sudo_calls.append(cmd)
        out, rc = b"", 0
        if cmd[0] == "install":
            shutil.copy(cmd[-2], cmd[-1])
        elif cmd[0] == "rm":
            Path(cmd[-1]).unlink(missing_ok=True)
        elif cmd[:2] == ("sshd", "-t"):
            rc = self.sshd_t_rc
        elif cmd[:2] == ("sshd", "-T"):
            out = (self.dump_override or fake_dump(mesh.DROPIN.read_text())).encode()
        if check and rc:
            raise mc.MeshError("sudo failed")
        return subprocess.CompletedProcess(cmd, rc, out, b"bad config" if rc else b"")

    def test_installs_checks_reloads_and_records(self):
        self.assertEqual(self.run_cli("harden"), 0)
        self.assertEqual(mesh.DROPIN.read_text(), mesh.sshd_text(registry(), "arch") + "\n")
        self.assertIn(("systemctl", "reload", "sshd"), self.sudo_calls)
        reg = self.store["reg"]
        self.assertEqual(reg["revision"], 6)
        self.assertEqual(reg["machines"]["mac"]["hardened"], mesh.dt.date.today().isoformat())

    def test_failed_syntax_check_removes_new_file(self):
        self.sshd_t_rc = 1
        self.assertEqual(self.run_cli("harden"), 1)
        self.assertFalse(mesh.DROPIN.exists())
        self.assertNotIn(("systemctl", "reload", "sshd"), self.sudo_calls)
        self.assertEqual(self.store["reg"]["revision"], 5)

    def test_wrong_effective_value_restores_old_file(self):
        mesh.DROPIN.write_text("PasswordAuthentication no\n")
        self.dump_override = "passwordauthentication yes\n"
        self.assertEqual(self.run_cli("harden"), 1)
        self.assertEqual(mesh.DROPIN.read_text(), "PasswordAuthentication no\n")
        self.assertTrue(any(p.name.startswith("10-mesh-hardening.conf.") for p in (mesh.SSH_DIR / "archive").iterdir()))
        self.assertNotIn(("systemctl", "reload", "sshd"), self.sudo_calls)
        self.assertEqual(self.store["reg"]["revision"], 5)

    def test_up_to_date_and_recorded_changes_nothing(self):
        text = mesh.sshd_text(registry(), "arch").replace("revision 5", "revision 3")
        mesh.DROPIN.write_text(text + "\n")
        self.store["reg"]["machines"]["mac"]["hardened"] = "2026-12-01"
        self.assertEqual(self.run_cli("harden"), 0)
        self.assertEqual(self.sudo_calls, [])
        self.assertEqual(self.store["reg"]["revision"], 5)

    def test_refuses_windows(self):
        mc.local_os = lambda: "windows"
        self.assertEqual(self.run_cli("harden"), 1)
        self.assertEqual(self.sudo_calls, [])


class Publish(unittest.TestCase):
    """publish：git、gh、ssh 與 apply 換成記錄呼叫的假版本。"""

    def setUp(self):
        self.saved = (mesh.git, mesh.gh, mesh.ssh_run, mesh.cmd_verify, mc.apply, mc.load_registry, mc.local_os)
        self.reg = registry()
        mc.load_registry = lambda: copy.deepcopy(self.reg)
        mc.local_os = lambda: "macos"
        self.ahead = "c1\nc2\n"
        self.files = "mesh/mesh.json.age\n"
        self.branch = "main"
        self.calls: list[tuple] = []
        self.ssh_rc: dict[str, int] = {}
        mesh.git = self.fake_git
        mesh.gh = lambda *a, **k: self.record("gh", a, rc=1 if a[:2] == ("pr", "view") else 0)
        mesh.ssh_run = lambda alias, cmd: self.record("ssh", (alias, cmd), rc=self.ssh_rc.get(alias, 0),
                                                       out="完成".encode())
        mesh.cmd_verify = lambda args: self.calls.append(("verify",)) or 0
        mc.apply = lambda *a, **k: self.calls.append(("apply", a[1])) or True

    def tearDown(self):
        (mesh.git, mesh.gh, mesh.ssh_run, mesh.cmd_verify, mc.apply, mc.load_registry, mc.local_os) = self.saved

    def record(self, tool, args, rc=0, out=b""):
        self.calls.append((tool, *args))
        return subprocess.CompletedProcess(args, rc, out, b"")

    def fake_git(self, *a, check=True):
        out = {"rev-parse": self.branch, "rev-list": self.ahead, "diff": self.files,
               "log": "chore(mesh): x"}.get(a[0], "")
        return self.record("git", a, out=out.encode())

    def run_cli(self, *argv: str) -> int:
        with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
            return mesh.main(["--self", "mac", "publish", "--yes", *argv])

    def test_merges_through_pr_then_applies_everywhere(self):
        self.assertEqual(self.run_cli(), 0)
        git = [c[1:] for c in self.calls if c[0] == "git"]
        self.assertIn(("push", "--quiet", "origin", "c2:refs/heads/mesh/rev-5"), git)
        self.assertIn(("push", "--quiet", "origin", "--delete", "mesh/rev-5"), git)
        gh = [c[1:] for c in self.calls if c[0] == "gh"]
        self.assertEqual(gh[1][:6], ("pr", "create", "--base", "main", "--head", "mesh/rev-5"))
        self.assertEqual(gh[2], ("pr", "merge", "mesh/rev-5", "--merge", "--match-head-commit", "c2"))
        order = [c[0] for c in self.calls]
        self.assertLess(order.index("apply"), order.index("ssh"))
        self.assertEqual([c[1] for c in self.calls if c[0] == "ssh"], ["win"])
        self.assertIn("OutputEncoding", [c for c in self.calls if c[0] == "ssh"][0][2])
        self.assertEqual(order[-1], "verify")

    def test_nothing_to_publish_still_applies(self):
        self.ahead = ""
        self.assertEqual(self.run_cli(), 0)
        self.assertFalse([c for c in self.calls if c[0] == "gh"])
        self.assertIn(("ssh", "win"), [c[:2] for c in self.calls])

    def test_refuses_commits_outside_registry(self):
        self.files = "mesh/mesh.json.age\nmesh/mesh.py\n"
        self.assertEqual(self.run_cli(), 1)
        self.assertFalse([c for c in self.calls if c[0] in ("gh", "apply", "ssh")])
        self.assertFalse([c for c in self.calls if c[:2] == ("git", "push")])

    def test_refuses_other_branch(self):
        self.branch = "feat/x"
        self.assertEqual(self.run_cli(), 1)
        self.assertFalse([c for c in self.calls if c[0] in ("gh", "apply", "ssh")])

    def test_unreachable_alias_falls_back_and_failure_is_reported(self):
        self.ssh_rc = {"win": 255, "win-lan": 255}
        self.assertEqual(self.run_cli(), 1)
        self.assertEqual([c[1] for c in self.calls if c[0] == "ssh"], ["win", "win-lan"])
        self.assertNotIn(("verify",), self.calls)

    def test_windows_ssh_session_skips_fan_out(self):
        mc.local_os = lambda: "windows"
        env = dict(mesh.os.environ, SSH_CONNECTION="x")
        saved = mesh.os.environ
        mesh.os.environ = env
        try:
            self.assertEqual(self.run_cli(), 0)
        finally:
            mesh.os.environ = saved
        self.assertFalse([c for c in self.calls if c[0] == "ssh"])

    def test_posix_remote_command_uses_login_shell(self):
        cmd = mesh.remote_apply_command("macos")
        self.assertTrue(cmd.startswith('exec "$SHELL" -lc \''))
        self.assertNotIn("'", cmd[len('exec "$SHELL" -lc \''):-1])


# 假 ssh 模擬 Windows ssh.exe 在 ssh 工作階段裡的行為：帶 -vv 而 stderr 不是 NUL 時不會結束。
# 這裡改成立刻以 99 失敗，測試不必等逾時。debug 依 -E 寫檔，否則寫 stderr。
FAKE_SSH = r'''#!{python}
import os, sys
args = sys.argv[1:]
log = args[args.index("-E") + 1] if "-E" in args else None
if "-vv" in args and not os.path.samestat(os.fstat(2), os.stat(os.devnull)):
    sys.exit(99)
lines = ["debug1: kex: algorithm: mlkem768x25519-sha256",
         "debug1: kex: host key algorithm: rsa-sha2-512",
         "debug1: Host 'mesh-win' is known and matches the RSA host key.",
         "debug1: Authentications that can continue: publickey"]
ok = os.environ.get("FAKE_SSH_RESULT") != "denied"
lines.append('Authenticated to 192.0.2.73 ([192.0.2.73]:22) using "publickey".' if ok
             else "bob@192.0.2.73: Permission denied (publickey).")
out = open(log, "a") if log else sys.stderr
out.write("\n".join(lines) + "\n")
sys.exit(0 if ok else 255)
'''


class Verify(unittest.TestCase):
    def setUp(self):
        bindir = WORK / "fake-ssh-bin"
        bindir.mkdir(exist_ok=True)
        fake = bindir / "ssh"
        fake.write_text(FAKE_SSH.format(python=sys.executable))
        fake.chmod(0o755)
        self.saved_env = dict(mesh.os.environ)
        mesh.os.environ["PATH"] = f"{bindir}{mesh.os.pathsep}{self.saved_env['PATH']}"
        self.policy = registry()["policy"]

    def tearDown(self):
        mesh.os.environ.clear()
        mesh.os.environ.update(self.saved_env)

    def test_debug_goes_to_log_file_not_stderr(self):
        self.assertEqual(mesh.probe("win", WORK / "ssh_config", self.policy), [])

    def test_failure_reason_comes_from_log(self):
        mesh.os.environ["FAKE_SSH_RESULT"] = "denied"
        self.assertEqual(mesh.probe("win", WORK / "ssh_config", self.policy),
                         ["登入失敗：bob@192.0.2.73: Permission denied (publickey)."])


def main() -> int:
    if not (shutil.which("ssh") and shutil.which("ssh-keygen")):
        print("mesh_test: 需要 ssh 與 ssh-keygen", file=sys.stderr)
        return 2
    try:
        for name in ("mac_user", "win_user", "old_user", "next_user"):
            KEYS[name] = keygen(name, 4096)
        for name in ("mac_host", "win_host", "old_host", "next_host"):
            KEYS[name] = keygen(name, 3072)
        KEYS["rsa2048"] = keygen("rsa2048", 2048)
        KEYS["ed25519"] = keygen("ed25519", 0, "ed25519")
        result = unittest.main(exit=False, verbosity=1).result
        return 0 if result.wasSuccessful() else 1
    finally:
        shutil.rmtree(WORK, ignore_errors=True)


if __name__ == "__main__":
    sys.exit(main())
