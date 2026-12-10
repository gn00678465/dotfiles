#!/usr/bin/env -S uv run --quiet --script
# /// script
# requires-python = ">=3.11"
# dependencies = []
# ///
"""mesh：依加密登記表 mesh/mesh.json.age 管理 SSH mesh。

讀取：status、apply、verify、sshd-config。修改登記表：join、rotate、retire、revoke、set。
欄位與規則見 docs/mesh-registry.md。
"""
from __future__ import annotations

import argparse
import copy
import datetime as dt
import difflib
import getpass
import json
import re
import shutil
import socket
import subprocess
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import meshcore as mc  # noqa: E402

SSH_DIR = Path.home() / ".ssh"
VERIFY_TIMEOUT = 8
SET_FIELDS = {"user", "authorized_keys_file", "hardened", *mc.ADDRESS_FIELDS}


def context(args: argparse.Namespace) -> tuple[dict, str, Path]:
    reg = mc.load_registry()
    self_id = mc.detect_self(reg, SSH_DIR, args.self)
    ak = mc.expand(reg["machines"][self_id]["authorized_keys_file"])
    return reg, self_id, ak


# ---- 讀取類指令 -----------------------------------------------------------

def cmd_status(args: argparse.Namespace) -> int:
    reg, self_id, ak = context(args)
    applied = mc.read_state(SSH_DIR).get("applied_revision")
    lag = "最新" if applied == reg["revision"] else f"落後，最後套用 revision {applied}" if applied else "從未套用"
    print(f"登記表 revision {reg['revision']}（{reg['updated']}）；本機 {self_id}：{lag}")
    print(f"{'機器':<10}{'狀態':<12}{'系統':<9}{'使用者':<9}{'強化':<12}別名")
    for mid, m in sorted(reg["machines"].items()):
        names = " ".join(a for a, _ in mc.aliases(mid, m)) if m["status"] == "active" else "-"
        mark = "*" if mid == self_id else " "
        print(f"{mark}{mid:<9}{m['status']:<12}{m['os']:<9}{m['user']:<9}{m['hardened'] or '-':<12}{names}")
    changes = mc.plan(reg, self_id, SSH_DIR, ak)
    print("待套用的變更：" + ("無" if not changes else ""))
    if changes:
        mc.show_plan(changes, ak, SSH_DIR / "known_hosts.mesh", args.verbose)
    unmanaged = unmanaged_keys(reg, mc.read_text(ak))
    if unmanaged:
        print(f"{ak} 裡不由 mesh 管理的金鑰（mesh 不會刪除，請自行確認）：")
        for alg, desc in unmanaged:
            warn = "；演算法不符合政策，sshd 不會接受" if alg != "ssh-rsa" else ""
            print(f"  ! {desc}{warn}")
    return 0


def unmanaged_keys(reg: dict, text: str | None) -> list[tuple[str, str]]:
    known = {k["public_key"].split()[1] for m in reg["machines"].values() for kind in mc.MIN_BITS for k in m[kind]}
    out = []
    for line in mc.without_block(mc.split_lines(text)[0], "授權檔"):
        hit = mc.key_in_line(line)
        if hit and hit[1] not in known:
            out.append((hit[0], mc.describe(f"{hit[0]} {hit[1]} {line.split(hit[1], 1)[1].strip()}")))
    return out


def cmd_apply(args: argparse.Namespace) -> int:
    reg, self_id, ak = context(args)
    if args.dry_run:
        changes = mc.plan(reg, self_id, SSH_DIR, ak)
        print(f"revision {reg['revision']} 對 {self_id} 的變更：" + ("無" if not changes else ""))
        mc.show_plan(changes, ak, SSH_DIR / "known_hosts.mesh", True)
        return 0
    mc.apply(reg, self_id, SSH_DIR, ak, yes=args.yes, verbose=args.verbose)
    return 0


def probe(cmd: list[str], pol: dict) -> list[str]:
    """連一次對方並回傳不符合政策的項目；空清單代表通過。"""
    try:
        # stdin 不繼承：在 ssh 工作階段裡執行時，Windows 的 ssh.exe 會等這個 stdin 而卡住。
        r = subprocess.run(cmd, capture_output=True, stdin=subprocess.DEVNULL, timeout=VERIFY_TIMEOUT * 3)
    except subprocess.TimeoutExpired:
        return ["逾時"]
    err = r.stderr.decode("utf-8", "replace")
    kex = re.search(r"kex: algorithm: (\S+)", err)
    hka = re.search(r"kex: host key algorithm: (\S+)", err)
    methods = set(",".join(re.findall(r"Authentications that can continue: (\S+)", err)).split(",")) - {""}
    problems = []
    if not kex or kex.group(1) not in pol["kex_algorithms"]:
        problems.append(f"KEX {kex.group(1) if kex else '未協商'}")
    if not hka or hka.group(1) not in pol["host_key_algorithms"]:
        problems.append(f"host key {hka.group(1) if hka else '未協商'}")
    if "is known and matches" not in err:
        problems.append("host key 不符或未釘選")
    if not re.search(r'Authenticated to .* using "publickey"', err) or r.returncode != 0:
        last = [line for line in err.splitlines() if not line.startswith("debug")]
        problems.append("登入失敗" + (f"：{last[-1].strip()}" if last else ""))
    if methods - {"publickey"}:
        problems.append(f"對方還接受 {','.join(sorted(methods - {'publickey'}))}")
    return problems


def cmd_verify(args: argparse.Namespace) -> int:
    reg, self_id, _ = context(args)
    cfg = SSH_DIR / "config"
    failed = 0
    for mid, m in mc.peers(reg, self_id):
        for alias, host in mc.aliases(mid, m):
            cmd = ["ssh", "-F", str(cfg), "-vv", "-o", "BatchMode=yes", "-o", f"ConnectTimeout={VERIFY_TIMEOUT}",
                   alias, "exit"]
            problems = probe(cmd, reg["policy"])
            failed += bool(problems)
            print(f"{'通過' if not problems else '失敗'}  {alias:<14}{host:<28}{'；'.join(problems)}")
    print("全部通過。" if not failed else f"{failed} 個別名未通過。")
    return 1 if failed else 0


def cmd_sshd_config(args: argparse.Namespace) -> int:
    reg = mc.load_registry()
    pol, os_name = reg["policy"], args.os or mc.local_os()
    host_key = "__PROGRAMDATA__/ssh/ssh_host_rsa_key" if os_name == "windows" else "/etc/ssh/ssh_host_rsa_key"
    lines = [f"# 由 mesh sshd-config 依登記表 revision {reg['revision']} 產生（{os_name}）。"]
    if os_name == "windows":
        lines.append("# Windows：來源網段由防火牆規則限制，不用 AllowUsers。")
    else:
        lines += ["# 用全域 AllowUsers 而不是 Match：drop-in 裡的 Match 會吃掉之後讀到的所有設定。",
                  "AllowUsers " + " ".join(f"*@{c}" for c in pol["allowed_sources"])]
    lines += ["PasswordAuthentication no", "KbdInteractiveAuthentication no", "PubkeyAuthentication yes",
              "AuthenticationMethods publickey",
              f"PubkeyAcceptedAlgorithms {','.join(pol['pubkey_accepted_algorithms'])}",
              f"KexAlgorithms {','.join(pol['kex_algorithms'])}",
              f"HostKey {host_key}", f"HostKeyAlgorithms {','.join(pol['host_key_algorithms'])}"]
    print("\n".join(lines))
    return 0


# ---- 修改登記表 -----------------------------------------------------------

def git(*args: str, check: bool = True) -> subprocess.CompletedProcess:
    return mc.run(["git", "-C", str(mc.SOURCE), *args], check=check)


def redacted(reg: dict) -> list[str]:
    shown = copy.deepcopy(reg)
    for m in shown["machines"].values():
        for kind in mc.MIN_BITS:
            for k in m[kind]:
                k.pop("public_key", None)
    return json.dumps(shown, indent=2, ensure_ascii=False).splitlines()


def mutate(args: argparse.Namespace, change, message: str) -> dict:
    """先同步，在記憶體裡修改、驗證、顯示差異，確認後加密寫回並 commit。"""
    if git("status", "--porcelain", "--", "mesh/mesh.json.age").stdout.strip():
        raise mc.MeshError("mesh/mesh.json.age 有未提交的變更；先處理再修改登記表")
    if not args.no_pull:
        git("pull", "--ff-only", "--quiet")
    old = mc.load_registry()
    new = change(copy.deepcopy(old))
    new["revision"] = old["revision"] + 1
    new["updated"] = dt.date.today().isoformat()
    mc.validate(new)
    print(f"登記表 revision {old['revision']} → {new['revision']}：")
    for line in difflib.unified_diff(redacted(old), redacted(new), lineterm="", n=2):
        if not line.startswith(("---", "+++")):
            print("  " + line)
    mc.confirm(args.yes, "寫入登記表並 commit？")
    mc.save_registry(new)
    git("add", "--", "mesh/mesh.json.age")
    git("commit", "--quiet", "-m", f"chore(mesh): {message}（revision {new['revision']}）",
        "--", "mesh/mesh.json.age")
    print(f"已 commit。用 git -C {mc.SOURCE} push 推送，再到其他機器 git pull 後執行 mesh apply。")
    return new


def key_entry(public_key: str, state: str, comment: str | None = None) -> dict:
    alg, blob = mc.key_blob(public_key)
    entry: dict = {"state": state}
    if comment is not None:
        entry["comment"] = comment
    entry.update(added=dt.date.today().isoformat(), fingerprint=mc.fingerprint(blob),
                 public_key=f"{alg} {public_key.split()[1]}")
    return entry


def new_user_key(label: str) -> Path:
    """產生沒有密碼的 RSA 4096 使用者金鑰（policy.user_key）；已存在就沿用。"""
    month = dt.date.today().strftime("%Y%m")
    path = SSH_DIR / f"id_rsa4096_{label}_{month}"
    if path.exists() and not path.with_suffix(".pub").exists():
        raise mc.MeshError(f"{path} 存在但沒有 .pub")
    if not path.exists():
        SSH_DIR.mkdir(mode=0o700, exist_ok=True)
        mc.run(["ssh-keygen", "-q", "-t", "rsa", "-b", "4096", "-N", "", "-C", f"{label}-{month}", "-f", str(path)])
        print(f"已產生 {path}")
    return path


def tailscale_self() -> dict:
    exe = shutil.which("tailscale") or "/Applications/Tailscale.app/Contents/MacOS/Tailscale"
    me = json.loads(mc.run([exe, "status", "--json"]).stdout.decode("utf-8"))["Self"]
    ips = me.get("TailscaleIPs", [])
    return {"tailscale": me["DNSName"].split(".")[0],
            "tailscale_v4": next((i for i in ips if ":" not in i), None),
            "tailscale_v6": next((i for i in ips if ":" in i), None)}


def cmd_join(args: argparse.Namespace) -> int:
    host_pub = (mc.read_text(mc.host_key_pub()) or "").strip()
    if not host_pub.startswith("ssh-rsa "):
        raise mc.MeshError(f"找不到 RSA host key {mc.host_key_pub()}；先啟用 sshd 並產生 host key")
    label = socket.gethostname().split(".")[0]
    pub = mc.read_text(new_user_key(label).with_suffix(".pub")).strip()
    addrs = {**tailscale_self(), "lan": None if args.lan == "none" else args.lan}
    os_name = mc.local_os()

    def change(reg: dict) -> dict:
        old = reg["machines"].get(args.id)
        if old and old["status"] != "rebuilding":
            raise mc.MeshError(f"{args.id} 的狀態是 {old['status']}；只有 rebuilding 或新的代號能 join")
        reg["machines"][args.id] = {
            "status": "active", "os": os_name, "user": args.user or getpass.getuser(),
            "host_key_alias": f"mesh-{args.id}", "addresses": addrs,
            "authorized_keys_file": (old or {}).get("authorized_keys_file") or default_ak(os_name),
            "hardened": None,
            "user_keys": [key_entry(pub, "current", pub.split()[-1])],
            "host_keys": [key_entry(host_pub, "current")],
        }
        return reg

    mutate(args, change, f"{args.id} 加入")
    print(f"接著：在本機 mesh apply；sshd 強化用 mesh sshd-config 的內容，完成後 mesh set {args.id} hardened=<日期>")
    return 0


def default_ak(os_name: str) -> str:
    return "C:/ProgramData/ssh/administrators_authorized_keys" if os_name == "windows" else "~/.ssh/authorized_keys"


def promote(keys: list[dict]) -> None:
    for k in keys:
        if k["state"] == "current":
            k["state"] = "retired"
    for k in keys:
        if k["state"] == "next":
            k["state"] = "current"


def cmd_rotate(args: argparse.Namespace) -> int:
    reg, self_id, _ = context(args)
    kind = "host_keys" if args.host else "user_keys"
    if args.step == "start":
        if args.host:
            pub = (mc.read_text(Path(args.pub)) if args.pub else None) or ""
            if not pub.strip():
                raise mc.MeshError("host key 輪換要用 --pub 指定新 host key 的 .pub")
            entry = key_entry(pub.strip(), "next")
        else:
            label = socket.gethostname().split(".")[0]
            stamp = f"{dt.date.today():%Y%m%d}"
            path = SSH_DIR / f"id_rsa4096_{label}_{stamp}"
            if path.exists():
                raise mc.MeshError(f"{path} 已存在")
            mc.run(["ssh-keygen", "-q", "-t", "rsa", "-b", "4096", "-N", "", "-C", f"{label}-{stamp}", "-f", str(path)])
            pub = mc.read_text(path.with_suffix(".pub")).strip()
            entry = key_entry(pub, "next", pub.split()[-1])

        def start(r: dict) -> dict:
            if any(k["state"] == "next" for k in r["machines"][self_id][kind]):
                raise mc.MeshError("已經有 next 金鑰；先 rotate finish")
            r["machines"][self_id][kind].append(entry)
            return r
        mutate(args, start, f"{self_id} 開始輪換{'host key' if args.host else '使用者金鑰'}")
        print("所有機器 apply 新的 revision 之後，再執行 mesh rotate finish。")
        return 0
    if not args.host and not args.force:
        check_next_key(reg, self_id)

    def finish(r: dict) -> dict:
        keys = r["machines"][self_id][kind]
        if not any(k["state"] == "next" for k in keys):
            raise mc.MeshError("沒有 next 金鑰可以啟用")
        promote(keys)
        return r
    mutate(args, finish, f"{self_id} 完成{'host key' if args.host else '使用者金鑰'}輪換")
    return 0


def check_next_key(reg: dict, self_id: str) -> None:
    """每個 peer 都要已經接受 next 金鑰，否則啟用後會連不上。"""
    me = reg["machines"][self_id]
    nxt = [k for k in me["user_keys"] if k["state"] == "next"]
    if not nxt:
        raise mc.MeshError("沒有 next 金鑰可以啟用")
    files = [p for p in mc.identity_files(SSH_DIR, me) if mc.fingerprint(
        mc.key_blob(mc.read_text(p.with_suffix(".pub")))[1]) == nxt[0]["fingerprint"]]
    if not files:
        raise mc.MeshError("找不到 next 金鑰的私鑰檔")
    pol, bad = reg["policy"], []
    for mid, m in mc.peers(reg, self_id):
        alias, host = mc.aliases(mid, m)[0]
        # -F none：只用這把 next 金鑰，不讓 config 裡的 current 金鑰替它登入。
        opts = {"BatchMode": "yes", "IdentitiesOnly": "yes", "IdentityAgent": "none",
                "IdentityFile": str(files[0]), "ConnectTimeout": str(VERIFY_TIMEOUT),
                "HostKeyAlias": m["host_key_alias"], "UserKnownHostsFile": str(SSH_DIR / "known_hosts.mesh"),
                "StrictHostKeyChecking": "yes", "HostKeyAlgorithms": ",".join(pol["host_key_algorithms"]),
                "KexAlgorithms": ",".join(pol["kex_algorithms"]),
                "PubkeyAcceptedAlgorithms": ",".join(pol["pubkey_accepted_algorithms"])}
        cmd = ["ssh", "-F", "none", "-vv", *(x for k, v in opts.items() for x in ("-o", f"{k}={v}")),
               "-l", m["user"], host, "exit"]
        if probe(cmd, pol):
            bad.append(alias)
    if bad:
        raise mc.MeshError(f"{', '.join(bad)} 還不接受新金鑰；請先在那些機器 mesh apply（或加 --force）")


def set_status(status: str, verb: str):
    def cmd(args: argparse.Namespace) -> int:
        def change(r: dict) -> dict:
            if args.id not in r["machines"]:
                raise mc.MeshError(f"登記表沒有 {args.id}")
            m = r["machines"][args.id]
            m["status"] = status
            for kind in mc.MIN_BITS:
                for k in m[kind]:
                    k["state"] = "retired"
            return r
        mutate(args, change, f"{verb} {args.id}")
        if status == "revoked":
            print("緊急撤銷：立刻在其他每台機器 git pull 並 mesh apply；"
                  "若該機器可能外洩 age 私鑰，也要輪換 age 私鑰並重新加密登記表。")
        return 0
    return cmd


def cmd_set(args: argparse.Namespace) -> int:
    pairs = []
    for item in args.pairs:
        field, sep, value = item.partition("=")
        if not sep:
            raise mc.MeshError(f"格式是 欄位=值：{item}")
        pairs.append((field, None if value in ("", "none", "null") else value))

    def change(r: dict) -> dict:
        if args.id == "policy":
            for field, value in pairs:
                if field not in mc.POLICY_LISTS:
                    raise mc.MeshError(f"policy 只能改 {', '.join(mc.POLICY_LISTS)}")
                r["policy"][field] = [v.strip() for v in (value or "").split(",") if v.strip()]
            return r
        m = r["machines"].get(args.id)
        if m is None:
            raise mc.MeshError(f"登記表沒有 {args.id}")
        for field, value in pairs:
            if field not in SET_FIELDS:
                raise mc.MeshError(f"只能改 {', '.join(sorted(SET_FIELDS))}")
            if field == "hardened" and value:
                dt.date.fromisoformat(value)
            (m["addresses"] if field in mc.ADDRESS_FIELDS else m)[field] = value
        return r
    mutate(args, change, f"更新 {args.id}：{', '.join(f for f, _ in pairs)}")
    return 0


# ---- CLI ------------------------------------------------------------------

def parser() -> argparse.ArgumentParser:
    p = argparse.ArgumentParser(prog="mesh", description=__doc__.splitlines()[0])
    p.add_argument("--self", help="本機在登記表的代號（預設以 host key 判斷）")
    sub = p.add_subparsers(dest="cmd", required=True)

    def add(name: str, fn, help_text: str, *, writes: bool = False) -> argparse.ArgumentParser:
        s = sub.add_parser(name, help=help_text)
        s.set_defaults(fn=fn)
        if writes:
            s.add_argument("--yes", action="store_true", help="不詢問，直接寫入")
            s.add_argument("--no-pull", action="store_true", help="修改前不執行 git pull --ff-only")
        return s

    add("status", cmd_status, "登記表摘要、本機落後狀態與待套用的變更").add_argument(
        "-v", "--verbose", action="store_true")
    s = add("apply", cmd_apply, "依登記表改寫本機的 SSH 設定")
    s.add_argument("--yes", action="store_true")
    s.add_argument("--dry-run", action="store_true")
    s.add_argument("-v", "--verbose", action="store_true")
    add("verify", cmd_verify, "實際連線每個 peer 別名並檢查政策")
    add("sshd-config", cmd_sshd_config, "印出依政策產生的 sshd 強化設定").add_argument(
        "--os", choices=sorted(mc.OSES))
    s = add("join", cmd_join, "把本機加入登記表（新機器或重建）", writes=True)
    s.add_argument("id")
    s.add_argument("--lan", required=True, help="區網位址：固定 IP、<LocalHostName>.local 或 none")
    s.add_argument("--user")
    s = add("rotate", cmd_rotate, "輪換本機金鑰：start 加入 next，finish 啟用", writes=True)
    s.add_argument("step", choices=["start", "finish"])
    s.add_argument("--host", action="store_true", help="輪換 host key（預設為使用者金鑰）")
    s.add_argument("--pub", help="新 host key 的 .pub（--host start 必填）")
    s.add_argument("--force", action="store_true", help="finish 時不檢查 peer 是否已接受新金鑰")
    add("retire", set_status("retired", "退役"), "退役一台機器", writes=True).add_argument("id")
    add("revoke", set_status("revoked", "撤銷"), "緊急撤銷一台機器的所有金鑰", writes=True).add_argument("id")
    s = add("set", cmd_set, "修改機器欄位或 policy", writes=True)
    s.add_argument("id", help="機器代號，或 policy")
    s.add_argument("pairs", nargs="+", metavar="欄位=值")
    return p


def main(argv: list[str] | None = None) -> int:
    args = parser().parse_args(argv)
    try:
        return args.fn(args)
    except mc.MeshError as e:
        print(f"mesh: {e}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    # Windows 主控台預設不是 UTF-8，中文訊息會變成亂碼或丟出 UnicodeEncodeError。
    for stream in (sys.stdout, sys.stderr):
        stream.reconfigure(encoding="utf-8")
    sys.exit(main())
