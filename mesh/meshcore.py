"""mesh 工具的核心：登記表的驗證與讀寫、產生 SSH 設定、套用與檢查。

指令層在 mesh.py；欄位與規則見 docs/mesh-registry.md。
"""
from __future__ import annotations

import base64
import datetime as dt
import difflib
import hashlib
import ipaddress
import json
import os
import re
import struct
import subprocess
import sys
from pathlib import Path

SOURCE = Path(__file__).resolve().parent.parent
REGISTRY = SOURCE / "mesh" / "mesh.json.age"
ARMOR = "-----BEGIN AGE ENCRYPTED FILE-----"
SCHEMA = 1
BEGIN, END = "# BEGIN ssh-mesh", "# END ssh-mesh"
MACHINE_STATUS = {"active", "rebuilding", "retired", "revoked"}
KEY_STATES = {"current", "next", "retired"}
OSES = {"macos", "windows", "arch"}
ADDRESS_FIELDS = ("tailscale", "tailscale_v4", "tailscale_v6", "lan")
POLICY_LISTS = ("kex_algorithms", "host_key_algorithms", "pubkey_accepted_algorithms", "allowed_sources")
MIN_BITS = {"user_keys": 4096, "host_keys": 3072}
ID_RE = re.compile(r"^[a-z][a-z0-9]*(?:-[a-z0-9]+)*$")
KEY_RE = re.compile(r"(?:^|\s)((?:ssh|ecdsa|sk)-[A-Za-z0-9@.-]+)\s+([A-Za-z0-9+/]+={0,2})(?=\s|$)")
HEADER_RE = re.compile(r"^\s*(host|match)(?:\s+|\s*=\s*)(.*)$", re.IGNORECASE)
LIVE = ("current", "next")
RUN_TIMEOUT = 120


class MeshError(Exception):
    pass


# ---- 公鑰 -----------------------------------------------------------------

def key_blob(public_key: str) -> tuple[str, bytes]:
    parts = public_key.split()
    if len(parts) < 2:
        raise MeshError(f"無法解析公鑰：{public_key[:40]}")
    try:
        return parts[0], base64.b64decode(parts[1], validate=True)
    except ValueError as e:
        raise MeshError(f"公鑰的 base64 無效：{parts[1][:20]}…") from e


def fingerprint(blob: bytes) -> str:
    return "SHA256:" + base64.b64encode(hashlib.sha256(blob).digest()).decode().rstrip("=")


def rsa_bits(blob: bytes) -> int:
    fields, i = [], 0
    while i + 4 <= len(blob):
        (n,) = struct.unpack(">I", blob[i:i + 4])
        fields.append(blob[i + 4:i + 4 + n])
        i += 4 + n
    if i != len(blob) or len(fields) != 3 or fields[0] != b"ssh-rsa":
        raise MeshError("不是 ssh-rsa 公鑰")
    return int.from_bytes(fields[2], "big").bit_length()


def describe(key_line: str) -> str:
    """「演算法 base64 [註解]」→ 指紋與註解，不顯示公鑰本身。"""
    alg, blob = key_blob(key_line)
    comment = " ".join(key_line.split()[2:])
    return f"{fingerprint(blob)} ({alg}{', ' + comment if comment else ''})"


def key_in_line(line: str) -> tuple[str, str] | None:
    """授權檔或 known_hosts 一行裡的 (演算法, base64)；註解與空行回傳 None。"""
    if not line.strip() or line.lstrip().startswith("#"):
        return None
    m = KEY_RE.search(line)
    return (m.group(1), m.group(2)) if m else None


# ---- 登記表 ---------------------------------------------------------------

def validate(reg: dict) -> None:
    errs: list[str] = []
    if reg.get("schema") != SCHEMA:
        errs.append(f"schema 必須是 {SCHEMA}")
    if not isinstance(reg.get("revision"), int) or reg["revision"] < 1:
        errs.append("revision 必須是正整數")
    pol = reg.get("policy") or {}
    for f in POLICY_LISTS:
        if not isinstance(pol.get(f), list) or not pol[f] or not all(isinstance(x, str) and x for x in pol[f]):
            errs.append(f"policy.{f} 必須是非空字串清單")
    for cidr in pol.get("allowed_sources") or []:
        try:
            ipaddress.ip_network(cidr)
        except ValueError:
            errs.append(f"policy.allowed_sources 有無效網段：{cidr}")
    seen: dict[str, str] = {}
    machines = reg.get("machines")
    if not isinstance(machines, dict):
        errs.append("machines 必須是物件")
        machines = {}
    for mid, m in machines.items():
        errs += [f"{mid}: {e}" for e in validate_machine(mid, m, seen)]
    if errs:
        raise MeshError("登記表無效：\n  " + "\n  ".join(errs))


def validate_machine(mid: str, m: dict, seen: dict[str, str]) -> list[str]:
    errs = []
    if not ID_RE.match(mid) or mid.endswith("-lan"):
        errs.append("代號只能用小寫英數與連字號，且不能以 -lan 結尾")
    if m.get("status") not in MACHINE_STATUS:
        errs.append(f"status 必須是 {sorted(MACHINE_STATUS)} 之一")
    if m.get("os") not in OSES:
        errs.append(f"os 必須是 {sorted(OSES)} 之一")
    if not isinstance(m.get("user"), str) or not m["user"]:
        errs.append("user 不能是空的")
    if m.get("host_key_alias") != f"mesh-{mid}":
        errs.append(f"host_key_alias 必須是 mesh-{mid}")
    addrs = m.get("addresses")
    if not isinstance(addrs, dict) or set(addrs) != set(ADDRESS_FIELDS):
        errs.append(f"addresses 必須剛好有 {', '.join(ADDRESS_FIELDS)}")
    for kind in MIN_BITS:
        keys = m.get(kind)
        if not isinstance(keys, list):
            errs.append(f"{kind} 必須是清單")
            continue
        states = [k.get("state") for k in keys]
        if states.count("current") > 1 or states.count("next") > 1:
            errs.append(f"{kind} 最多一把 current、一把 next")
        if "next" in states and "current" not in states:
            errs.append(f"{kind} 有 next 卻沒有 current")
        if m.get("status") == "active" and "current" not in states:
            errs.append(f"active 機器的 {kind} 必須有 current")
        for k in keys:
            errs += validate_key(kind, k, seen, mid)
    return errs


def validate_key(kind: str, k: dict, seen: dict[str, str], mid: str) -> list[str]:
    if k.get("state") not in KEY_STATES:
        return [f"{kind} 的 state 必須是 {sorted(KEY_STATES)} 之一"]
    try:
        alg, blob = key_blob(k.get("public_key", ""))
        bits = rsa_bits(blob)
    except MeshError as e:
        return [f"{kind}: {e}"]
    errs = []
    if alg != "ssh-rsa":
        errs.append(f"{kind}: 只接受 ssh-rsa，看到 {alg}")
    if bits < MIN_BITS[kind]:
        errs.append(f"{kind}: RSA {bits} 位元，低於 {MIN_BITS[kind]}")
    fp = fingerprint(blob)
    if k.get("fingerprint") != fp:
        errs.append(f"{kind}: fingerprint {k.get('fingerprint')} 與公鑰算出的 {fp} 不符")
    if fp in seen:
        errs.append(f"{kind}: 公鑰 {fp} 已出現在 {seen[fp]}")
    seen[fp] = mid
    return errs


def run(cmd: list[str], *, data: bytes | None = None, check: bool = True,
        timeout: int = RUN_TIMEOUT, cwd: Path | None = None) -> subprocess.CompletedProcess:
    try:
        # 沒有 data 時 stdin 不繼承：在 ssh 工作階段裡，Windows 的 ssh.exe 會等這個 stdin 而卡住。
        r = subprocess.run(cmd, input=data, capture_output=True, timeout=timeout, cwd=cwd,
                           stdin=None if data is not None else subprocess.DEVNULL)
    except FileNotFoundError as e:
        raise MeshError(f"找不到指令 {cmd[0]}") from e
    except subprocess.TimeoutExpired as e:
        raise MeshError(f"{' '.join(cmd[:3])} 超過 {timeout} 秒沒有結束") from e
    if check and r.returncode != 0:
        err = r.stderr.decode("utf-8", "replace").strip()
        raise MeshError(f"{' '.join(cmd[:3])} 失敗（結束碼 {r.returncode}）：{err}")
    return r


def load_registry() -> dict:
    if not REGISTRY.exists():
        raise MeshError(f"找不到登記表 {REGISTRY}")
    plain = run(["chezmoi", "decrypt", str(REGISTRY)]).stdout
    reg = json.loads(plain.decode("utf-8"))
    validate(reg)
    return reg


def save_registry(reg: dict) -> None:
    plain = (json.dumps(reg, indent=2, ensure_ascii=False) + "\n").encode("utf-8")
    armored = run(["chezmoi", "encrypt"], data=plain).stdout
    if not armored.startswith(ARMOR.encode()):
        raise MeshError("chezmoi encrypt 的輸出不是 age armor")
    tmp = REGISTRY.with_name(REGISTRY.name + ".tmp")
    tmp.write_bytes(armored)
    try:
        if run(["chezmoi", "decrypt", str(tmp)]).stdout != plain:
            raise MeshError("加密後解不回相同內容，登記表未寫入")
        os.replace(tmp, REGISTRY)
    finally:
        tmp.unlink(missing_ok=True)


def peers(reg: dict, self_id: str, statuses=("active",)) -> list[tuple[str, dict]]:
    return [(mid, m) for mid, m in sorted(reg["machines"].items())
            if mid != self_id and m["status"] in statuses]


def aliases(mid: str, m: dict) -> list[tuple[str, str]]:
    a = m["addresses"]
    out = []
    if a["tailscale_v4"] or a["tailscale"]:
        out.append((mid, a["tailscale_v4"] or a["tailscale"]))
    if a["lan"]:
        out.append((f"{mid}-lan", a["lan"]))
    return out


def live_keys(m: dict, kind: str) -> list[dict]:
    # current 排在 next 前面：ssh 依序嘗試 IdentityFile，輪換期間先用已被接受的那把。
    return sorted((k for k in m[kind] if k["state"] in LIVE), key=lambda k: LIVE.index(k["state"]))


# ---- 本機 -----------------------------------------------------------------

def host_key_pub() -> Path:
    base = Path(os.environ.get("PROGRAMDATA", r"C:\ProgramData")) / "ssh" if os.name == "nt" else Path("/etc/ssh")
    return base / "ssh_host_rsa_key.pub"


def local_os() -> str:
    if os.name == "nt":
        return "windows"
    return "macos" if sys.platform == "darwin" else "arch"


def state_path(ssh_dir: Path) -> Path:
    return ssh_dir / "mesh-state.json"


def read_state(ssh_dir: Path) -> dict:
    text = read_text(state_path(ssh_dir))
    return json.loads(text) if text else {}


def detect_self(reg: dict, ssh_dir: Path, override: str | None) -> str:
    if override:
        if override not in reg["machines"]:
            raise MeshError(f"登記表沒有 {override}")
        return override
    try:
        text = read_text(host_key_pub())
    except MeshError:
        # Windows 上沒提權的工作階段讀不到 host key；改用上次 apply 記下的代號。
        text = None
    if text:
        fp = fingerprint(key_blob(text)[1])
        hits = [mid for mid, m in reg["machines"].items()
                if any(k["fingerprint"] == fp for k in m["host_keys"])]
        if hits:
            return hits[0]
    saved = read_state(ssh_dir).get("self")
    if saved in reg["machines"]:
        return saved
    raise MeshError("無法從 host key 判斷本機是哪一台；用 --self <代號> 指定")


def identity_files(ssh_dir: Path, m: dict) -> list[Path]:
    want = {k["fingerprint"]: k["state"] for k in live_keys(m, "user_keys")}
    found: dict[str, Path] = {}
    for pub in sorted(ssh_dir.glob("*.pub")):
        try:
            fp = fingerprint(key_blob(pub.read_text(encoding="utf-8"))[1])
        except (MeshError, OSError, UnicodeDecodeError):
            continue
        if fp in want and pub.with_suffix("").exists():
            found[fp] = pub.with_suffix("")
    missing = [fp for fp, st in want.items() if st == "current" and fp not in found]
    if missing:
        raise MeshError(f"{ssh_dir} 裡找不到本機 current 使用者金鑰 {missing[0]} 的私鑰")
    return [found[fp] for fp in want if fp in found]


def ssh_path(p: Path) -> str:
    try:
        s = "~/" + p.relative_to(Path.home()).as_posix()
    except ValueError:
        s = p.as_posix()
    return f'"{s}"' if " " in s else s


def expand(p: str) -> Path:
    return Path(os.path.expanduser(p))


# ---- 產生設定 -------------------------------------------------------------

def header(reg: dict) -> str:
    return f"# 由 mesh apply 依登記表 revision {reg['revision']} 產生；不要手動修改。"


def render_conf(reg: dict, self_id: str, ids: list[Path], known_hosts: Path) -> str:
    pol = reg["policy"]
    lines = [header(reg), ""]
    for mid, m in peers(reg, self_id):
        for alias, host in aliases(mid, m):
            lines += [f"Host {alias}", f"    HostName {host}"]
            if host.endswith(".local"):
                # mDNS 可能先回 IPv6 link-local，對方的來源網段限制會拒絕它。
                lines.append("    AddressFamily inet")
            lines.append(f"    User {m['user']}")
            lines += [f"    IdentityFile {ssh_path(p)}" for p in ids]
            lines += [
                "    IdentitiesOnly yes",
                f"    HostKeyAlias {m['host_key_alias']}",
                f"    UserKnownHostsFile {ssh_path(known_hosts)}",
                "    StrictHostKeyChecking yes",
                f"    HostKeyAlgorithms {','.join(pol['host_key_algorithms'])}",
                f"    KexAlgorithms {','.join(pol['kex_algorithms'])}",
                f"    PubkeyAcceptedAlgorithms {','.join(pol['pubkey_accepted_algorithms'])}",
                "    PreferredAuthentications publickey",
                "",
            ]
    return "\n".join(lines).rstrip("\n") + "\n"


def render_known_hosts(reg: dict, self_id: str) -> str:
    lines = [header(reg)]
    for _, m in peers(reg, self_id, ("active", "revoked")):
        if m["status"] == "active":
            lines += [f"{m['host_key_alias']} {k['public_key']}" for k in live_keys(m, "host_keys")]
        else:
            lines += [f"@revoked * {k['public_key']}" for k in m["host_keys"]]
    return "\n".join(lines) + "\n"


def split_lines(text: str | None) -> tuple[list[str], str]:
    if not text:
        return [], "\n"
    nl = "\r\n" if "\r\n" in text else "\n"
    return text.replace("\r\n", "\n").rstrip("\n").split("\n"), nl


def join_lines(lines: list[str], nl: str) -> str:
    return nl.join(lines) + nl if lines else ""


def without_block(lines: list[str], what: str) -> list[str]:
    out, inside = [], False
    for line in lines:
        if line.startswith(BEGIN):
            if inside:
                raise MeshError(f"{what} 有巢狀的 {BEGIN}")
            inside = True
        elif line.startswith(END):
            if not inside:
                raise MeshError(f"{what} 有 {END} 卻沒有 {BEGIN}")
            inside = False
        elif not inside:
            out.append(line)
    if inside:
        raise MeshError(f"{what} 有 {BEGIN} 卻沒有 {END}")
    return out


def render_authorized(reg: dict, self_id: str, old: str | None) -> str:
    lines, nl = split_lines(old)
    others = {key_blob(k["public_key"])[1] for mid, m in reg["machines"].items() if mid != self_id
              for kind in MIN_BITS for k in m[kind]}
    allow = ",".join(reg["policy"]["allowed_sources"])
    block = [f"{BEGIN} revision {reg['revision']}；由 mesh apply 管理，區塊內不要手動修改"]
    for mid, m in peers(reg, self_id):
        for k in live_keys(m, "user_keys"):
            block.append(f'from="{allow}" {k["public_key"]} mesh:{mid}:{k.get("comment", "")}')
    block.append(END)
    kept = []
    # 區塊外與登記表相同的公鑰（手動加的舊紀錄、已退役或撤銷的金鑰）一律移除。
    for line in without_block(lines, "授權檔"):
        hit = key_in_line(line)
        if hit and base64.b64decode(hit[1]) in others:
            continue
        kept.append(line)
    while kept and not kept[0].strip():
        kept.pop(0)
    return join_lines(block + ([""] + kept if kept else []), nl)


def render_config(old: str | None, include: str, managed: set[str]) -> str:
    lines, nl = split_lines(old)
    lines = without_block(lines, "~/.ssh/config")
    heads = [i for i, line in enumerate(lines) if HEADER_RE.match(line)]
    drop: list[tuple[int, int]] = []
    for n, h in enumerate(heads):
        kw, rest = HEADER_RE.match(lines[h]).groups()
        if kw.lower() != "host":
            continue
        pats = rest.split("#", 1)[0].split()
        hit = [p for p in pats if p in managed]
        if not hit:
            continue
        if len(hit) != len(pats):
            raise MeshError(f"~/.ssh/config 第 {h + 1} 行的 Host 混有 mesh 別名與其他名稱，請手動拆開")
        start = h
        while start > 0 and lines[start - 1].lstrip().startswith("#"):
            start -= 1
        end = heads[n + 1] if n + 1 < len(heads) else len(lines)
        if end < len(lines):
            while end - 1 > h and lines[end - 1].lstrip().startswith("#"):
                end -= 1
        drop.append((start, end))
    for start, end in reversed(drop):
        del lines[start:end]
    while lines and not lines[-1].strip():
        lines.pop()
    while lines and not lines[0].strip():
        lines.pop(0)
    block = [BEGIN, f"Include {include}", END]
    return join_lines(block + ([""] + lines if lines else []), nl)


def strip_known_hosts(old: str | None, managed: set[str]) -> str | None:
    if old is None:
        return None
    lines, nl = split_lines(old)
    out = []
    for line in lines:
        f = line.split()
        hosts = f[1] if f and f[0].startswith("@") and len(f) > 1 else (f[0] if f else "")
        if not line.lstrip().startswith("#") and set(hosts.split(",")) & managed:
            continue
        out.append(line)
    return join_lines(out, nl)


# ---- 套用 -----------------------------------------------------------------

def read_text(path: Path) -> str | None:
    try:
        with open(path, encoding="utf-8", newline="") as f:
            return f.read()
    except FileNotFoundError:
        return None
    except PermissionError as e:
        raise MeshError(f"沒有權限讀取 {path}；Windows 上要在提權的工作階段執行（例如 ssh 登入）") from e


def write_text(path: Path, text: str) -> None:
    if not path.exists():
        os.close(os.open(path, os.O_CREAT | os.O_WRONLY, 0o600))
        if os.name == "nt":
            # 新檔會繼承 ~/.ssh 的 ACL，其中可能有其他群組（例如 CodexSandboxUsers）；
            # Windows 的 ssh 拒絕讀取別人也能存取的設定檔。比照既有的 config：
            # 不繼承，只給 SYSTEM、Administrators 與本人。
            run(["icacls", str(path), "/inheritance:r", "/grant:r", "*S-1-5-18:F", "*S-1-5-32-544:F",
                 f"{os.environ['USERNAME']}:F"])
    # 原地覆寫而不是 rename：保留既有檔案的權限與 Windows ACL（授權檔只能給 Administrators 與 SYSTEM）。
    with open(path, "w", encoding="utf-8", newline="") as f:
        f.write(text)


def plan(reg: dict, self_id: str, ssh_dir: Path, ak: Path) -> dict[Path, tuple[str | None, str]]:
    me = reg["machines"][self_id]
    conf, kh_mesh = ssh_dir / "mesh.conf", ssh_dir / "known_hosts.mesh"
    managed_ids = [mid for mid, _ in peers(reg, self_id, ("active", "retired", "revoked"))]
    managed_aliases = {f"{mid}{s}" for mid in managed_ids for s in ("", "-lan")}
    targets = {
        conf: render_conf(reg, self_id, identity_files(ssh_dir, me), kh_mesh),
        kh_mesh: render_known_hosts(reg, self_id),
        ssh_dir / "config": render_config(read_text(ssh_dir / "config"), ssh_path(conf), managed_aliases),
        ak: render_authorized(reg, self_id, read_text(ak)),
    }
    kh = strip_known_hosts(read_text(ssh_dir / "known_hosts"), {f"mesh-{mid}" for mid in managed_ids})
    if kh is not None:
        targets[ssh_dir / "known_hosts"] = kh
    changes = {}
    for path, new in targets.items():
        old = read_text(path)
        if old != new:
            changes[path] = (old, new)
    return changes


def key_set(text: str | None) -> dict[str, str]:
    """base64 → 「演算法 base64 註解」，供顯示與比較。"""
    out = {}
    for line in split_lines(text)[0]:
        hit = key_in_line(line)
        if hit:
            out[hit[1]] = f"{hit[0]} {hit[1]} {line.split(hit[1], 1)[1].strip()}".strip()
    return out


def show_plan(changes: dict, ak: Path, kh_mesh: Path, verbose: bool) -> None:
    for path, label in ((ak, "授權檔（誰能登入本機）"), (kh_mesh, "信任的對方 host key")):
        if path not in changes:
            continue
        old, new = key_set(changes[path][0]), key_set(changes[path][1])
        for b64 in new.keys() - old.keys():
            print(f"  + {label}：{describe(new[b64])}")
        for b64 in old.keys() - new.keys():
            print(f"  - {label}：{describe(old[b64])}")
    for path, (old, new) in changes.items():
        print(f"  * {'新建' if old is None else '修改'} {path}")
        if verbose:
            diff = difflib.unified_diff((old or "").splitlines(), new.splitlines(), str(path), str(path), lineterm="")
            for line in diff:
                print("    " + (line if not KEY_RE.search(line) else re.sub(r"AAAA[A-Za-z0-9+/=]{20,}", "AAAA…", line)))


def check_written(reg: dict, self_id: str, ssh_dir: Path, ak: Path) -> None:
    cfg = ssh_dir / "config"
    for mid, m in peers(reg, self_id):
        for alias, host in aliases(mid, m):
            out = run(["ssh", "-G", "-F", str(cfg), alias]).stdout.decode("utf-8", "replace")
            got = dict(line.split(" ", 1) for line in out.splitlines() if " " in line)
            want = {"hostname": host, "user": m["user"], "hostkeyalias": m["host_key_alias"]}
            bad = {k: got.get(k) for k, v in want.items() if got.get(k, "").lower() != v.lower()}
            if bad:
                raise MeshError(f"ssh -G {alias} 的結果不符：{bad}")
    for path in (ssh_dir / "known_hosts.mesh", ak):
        if key_set(read_text(path)):
            run(["ssh-keygen", "-l", "-f", str(path)])


def apply(reg: dict, self_id: str, ssh_dir: Path, ak: Path, *, yes: bool, verbose: bool,
          now: str | None = None) -> bool:
    applied = read_state(ssh_dir).get("applied_revision", 0)
    if reg["revision"] < applied:
        raise MeshError(f"登記表 revision {reg['revision']} 比本機最後套用的 {applied} 舊；拒絕套用（先 git pull）")
    changes = plan(reg, self_id, ssh_dir, ak)
    if not changes:
        print(f"本機設定已符合登記表 revision {reg['revision']}。")
        write_state(ssh_dir, self_id, reg["revision"])
        return False
    print(f"套用登記表 revision {reg['revision']} 到 {self_id}：")
    show_plan(changes, ak, ssh_dir / "known_hosts.mesh", verbose)
    confirm(yes, "寫入以上變更？")
    stamp = now or dt.datetime.now().strftime("%Y%m%d%H%M%S")
    archive = ssh_dir / "archive"
    archive.mkdir(exist_ok=True)
    if ak in changes and changes[ak][0] is not None:
        try:
            open(ak, "r+b").close()
        except PermissionError as e:
            raise MeshError(f"沒有權限寫入 {ak}；Windows 上要在提權的工作階段執行（例如 ssh 登入）") from e
    for path, (old, _) in changes.items():
        if old is not None:
            write_text(archive / f"{path.name}.{stamp}", old)
    done: list[Path] = []
    try:
        for path, (_, new) in changes.items():
            write_text(path, new)
            done.append(path)
        check_written(reg, self_id, ssh_dir, ak)
    except Exception:
        for path in done:
            old = changes[path][0]
            if old is None:
                path.unlink(missing_ok=True)
            else:
                write_text(path, old)
        print("寫入或檢查失敗，已還原所有檔案。", file=sys.stderr)
        raise
    write_state(ssh_dir, self_id, reg["revision"])
    print(f"完成；備份在 {archive}（.{stamp}）。接著執行 mesh verify。")
    return True


def write_state(ssh_dir: Path, self_id: str, revision: int) -> None:
    state = {"self": self_id, "applied_revision": revision,
             "applied_at": dt.datetime.now().astimezone().isoformat(timespec="seconds")}
    old = read_state(ssh_dir)
    if {k: old.get(k) for k in ("self", "applied_revision")} != {"self": self_id, "applied_revision": revision}:
        write_text(state_path(ssh_dir), json.dumps(state, ensure_ascii=False, indent=2) + "\n")


def confirm(yes: bool, question: str) -> None:
    if yes:
        return
    if not sys.stdin.isatty():
        raise MeshError("需要確認：在終端機執行，或確認內容後加 --yes")
    if input(f"{question} [y/N] ").strip().lower() not in ("y", "yes"):
        raise MeshError("已取消，沒有寫入任何檔案")
