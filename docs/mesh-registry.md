# SSH mesh 登記表

`mesh/mesh.json.age` 記錄 SSH mesh 裡每台機器的公開資訊：使用者名稱、位址、使用者公鑰、host 公鑰，以及整個 mesh 共用的政策。新機器加入或舊機器重建時，從這裡找到其他機器的公鑰，不必翻舊對話或去其他機器上查。

## 存放方式

- 檔案用 age 加密，收件者是 `age1pq1`（ML-KEM-768 + X25519），密文是 ASCII armor 格式。解密用的私鑰怎麼還原，見 AGENTS.md 的「Encryption (age)」一節。
- 登記表只放在 repo 裡。`.chezmoiignore` 排除了 `mesh/`，所以 `chezmoi apply` 不會把它放進 `$HOME`。
  - 讀：`chezmoi decrypt mesh/mesh.json.age`
  - 寫：`chezmoi encrypt`，這一步需要 age 1.3 以上的執行檔。
- 新機器還沒還原私鑰時，`apply` 不會碰到登記表，所以不會因為解不開而失敗。
- 只能用 `mesh` 指令修改登記表，見下方「`mesh` 工具」。
- `tests/cases/L3` 會檢查所有檔名像 `mesh*.json*` 的檔案，第一行必須是 age 的 armor 標頭；明文登記表進不了 repo。

## 結構

```json
{
  "schema": 1,
  "revision": 1,
  "updated": "2026-12-10",
  "policy": {
    "kex_algorithms": ["mlkem768x25519-sha256", "sntrup761x25519-sha512@openssh.com"],
    "host_key_algorithms": ["rsa-sha2-512"],
    "pubkey_accepted_algorithms": ["rsa-sha2-512"],
    "user_key": { "type": "rsa", "bits": 4096, "passphrase": false },
    "password_authentication": false,
    "allowed_sources": ["192.0.2.0/24", "100.64.0.0/10", "fd7a:115c:a1e0::/48"]
  },
  "machines": {
    "<id>": {
      "status": "active",
      "os": "macos",
      "user": "alice",
      "host_key_alias": "mesh-<id>",
      "addresses": {
        "tailscale": "<MagicDNS 短名稱>",
        "tailscale_v4": "100.64.0.1",
        "tailscale_v6": "fd7a:115c:a1e0::1",
        "lan": "192.0.2.10 或 <LocalHostName>.local"
      },
      "authorized_keys_file": "~/.ssh/authorized_keys",
      "hardened": "2026-12-10",
      "user_keys": [
        { "state": "current", "comment": "<id>-202612", "added": "2026-12-09",
          "fingerprint": "SHA256:...", "public_key": "ssh-rsa AAAA..." }
      ],
      "host_keys": [
        { "state": "current", "added": "2026-12-09",
          "fingerprint": "SHA256:...", "public_key": "ssh-rsa AAAA..." }
      ]
    }
  }
}
```

### 頂層欄位

| 欄位 | 說明 |
|---|---|
| `schema` | 結構版本。欄位的意義改變時才加 1。 |
| `revision` | 每次修改加 1。每台機器記錄自己最後套用的 revision，用來判斷是否落後。 |
| `updated` | 最後修改日期。 |
| `policy` | 整個 mesh 共用的 SSH 政策，`mesh` 工具依它產生設定。 |

### 機器欄位

| 欄位 | 說明 |
|---|---|
| `<id>` | 機器代號，也是 SSH 別名的前綴：`<id>` 走 Tailscale，`<id>-lan` 走區網。 |
| `status` | `active`：正常使用；`rebuilding`：重建中，沒有可信任的金鑰；`retired`：已退役；`revoked`：金鑰可能外洩，已撤銷。 |
| `os` | `macos`、`windows` 或 `arch`，決定 sshd 設定和授權檔的寫法。 |
| `host_key_alias` | `known_hosts` 用的名稱，同一台機器的不同位址共用一組 host key 紀錄。 |
| `addresses` | `tailscale` 是 MagicDNS 短名稱。`tailscale_v4`、`tailscale_v6` 是最後一次確認過的 IP。`lan` 在固定 IP 的機器上寫 IP；位址由 DHCP 分配的機器寫 mDNS 名稱（`<LocalHostName>.local`），IP 變了也不用改登記表。沒有的值寫 `null`。 |
| `authorized_keys_file` | 這台 sshd 讀取的授權檔。Windows 的系統管理員帳號用 `C:/ProgramData/ssh/administrators_authorized_keys`。 |
| `hardened` | sshd 強化完成的日期；還沒強化寫 `null`。 |
| `user_keys`、`host_keys` | 公鑰清單，每筆都有 `state`。 |

### 金鑰狀態

| `state` | 意義 |
|---|---|
| `current` | 使用中，產生設定時寫入授權檔與 `known_hosts`。 |
| `next` | 輪換中的新金鑰。和 `current` 一起寫入，讓每台機器在切換前就認得它。 |
| `retired` | 已停用，保留紀錄但不寫入任何設定。 |

`fingerprint` 必須等於由 `public_key` 算出的 SHA256 指紋。不一致時，工具拒絕讀取這份登記表。

其他驗證規則：

- 機器代號只能用小寫英數與連字號，不能以 `-lan` 結尾。`host_key_alias` 必須是 `mesh-<代號>`。
- 使用者金鑰必須是 RSA 4096 位元以上，host key 必須是 RSA 3072 位元以上，演算法只能是 `ssh-rsa`。
- 同一把公鑰不能出現兩次。每種金鑰最多一把 `current`、一把 `next`，有 `next` 就必須有 `current`。`active` 機器的兩種金鑰都必須有 `current`。

## 信任界線

age 只保證讀不到內容，不保證是誰寫的：只要拿到公開的收件者，任何人都能產生一份可以解密的新登記表。所以：

- `mesh apply` 套用前要列出這次新增和移除的公鑰，等使用者確認後才寫入。
- 每台機器只接受 `revision` 大於自己最後套用值的登記表。

## `mesh` 工具

程式在 `mesh/mesh.py`（指令）與 `mesh/meshcore.py`（登記表、產生設定、套用），只用 Python 標準函式庫，以 `uv run --script` 執行。兩個檔案和登記表一樣只放在 repo 裡：

- POSIX：`~/.local/bin/mesh` 啟動器
- Windows：pwsh profile 裡的 `mesh` 函式

兩者都用 `chezmoi source-path` 找到原始碼。

本機是哪一台，由 host key（`/etc/ssh/ssh_host_rsa_key.pub`，Windows 是 `%ProgramData%\ssh\ssh_host_rsa_key.pub`）的指紋比對登記表決定；比對不到時用 `--self <代號>` 指定。

### 不加入 mesh 的機器

age 私鑰目前只用來解開登記表，所以不加入 mesh 的機器不需要它。每台機器的 chezmoi config 有一個 `mesh` 值：

- 第一次 `chezmoi init` 時會問「Join the SSH mesh」，預設是加入。回答否，config 會記下 `mesh = false`，之後不再問。
- 回答否的機器，`chezmoi apply` 不設定 age、不詢問密碼短語、不還原私鑰，也不部署 `mesh` 啟動器或 pwsh 函式。`uv` 和 `age` 仍會安裝，它們本身是通用工具。
- 沒有終端機時不會詢問，直接當作加入。要讓這種機器不加入，先在 config 的 `[data]` 寫入 `mesh = false` 再執行 `chezmoi init`。
- 在這個開關出現前就設定好的機器，config 裡沒有這個值，一律當作加入，行為不變。

不加入的機器也不會出現在登記表裡。就算在那台機器上執行 `mesh apply`，也會停在「無法從 host key 判斷本機是哪一台」，不會寫入任何檔案。

### 讀取與套用

| 指令 | 作用 |
|---|---|
| `mesh status [-v]` | 列出登記表、本機最後套用的 revision、待套用的變更，以及授權檔裡不由 mesh 管理的金鑰。 |
| `mesh apply [--dry-run] [--yes] [-v]` | 依登記表改寫本機設定。寫入前列出新增和移除的公鑰並等待確認。 |
| `mesh verify` | 實際連線每個別名，檢查 KEX、host key 演算法、host key 釘選、公鑰登入，以及對方是否只接受 publickey。 |
| `mesh sshd-config [--os <系統>]` | 印出依 `policy` 產生的 sshd 強化設定，不寫入任何檔案。 |

`mesh apply` 會寫入這些檔案：

- `~/.ssh/mesh.conf`：每個 `active` peer 的 `<代號>`（Tailscale）與 `<代號>-lan` 區塊。`lan` 是 `.local` 名稱時加上 `AddressFamily inet`，因為 mDNS 可能先回 IPv6 link-local 位址，而對方的來源網段限制會拒絕它。
- `~/.ssh/known_hosts.mesh`：`active` peer 的 `current` 與 `next` host key；`revoked` 機器的 host key 寫成 `@revoked`。
- `~/.ssh/config`：最上方的 `# BEGIN ssh-mesh` 區塊，內容只有 `Include ~/.ssh/mesh.conf`。
- 本機的授權檔（`authorized_keys_file`）：最上方的 `# BEGIN ssh-mesh` 區塊，放 `active` peer 的 `current` 與 `next` 使用者公鑰，每把都加上 `from="<allowed_sources>"`。
- `~/.ssh/mesh-state.json`：本機代號與最後套用的 revision。

遷移與清理的規則：

- 第一次套用時，會移除 `config` 裡手寫的 mesh 別名 `Host` 區塊，連同緊接在前面的註解。同一行 `Host` 混有 mesh 別名和其他名稱時，工具會停下來，要你手動拆開。
- 會移除 `known_hosts` 裡的 `mesh-<代號>` 紀錄。
- 授權檔區塊以外，和登記表中其他機器相同的公鑰一律移除，包括已退役或撤銷的金鑰。其他金鑰保留不動，只在 `mesh status` 裡列出。
- `rebuilding` 機器的別名與紀錄不會被移除。

套用前，每個要修改的檔案先備份到 `~/.ssh/archive/<檔名>.<時間>`，再以原地覆寫的方式寫入，保留原本的權限與 Windows ACL。寫入後用 `ssh -G` 檢查每個別名，並用 `ssh-keygen -l` 解析金鑰檔；任何一步失敗就還原所有檔案。

登記表的 revision 比本機最後套用的值舊時，`apply` 會拒絕套用。在 Windows 上寫入 `administrators_authorized_keys` 需要提權的工作階段，用 `ssh` 登入的工作階段就可以。

Windows 上的限制：

- 讀取 host key 和 `administrators_authorized_keys` 都需要提權。沒提權時，`status` 與 `apply` 會停下來並說明原因；`verify` 改用 `mesh-state.json` 記錄的代號判斷本機。
- 在 `ssh` 登入的工作階段裡，`ssh.exe` 帶 `-vv` 時，只要 stderr 不是 NUL（pipe 或一般檔案都一樣）就不會結束。`mesh verify` 因此用 `-E` 把 debug 寫進暫存檔，可以經 ssh 執行。`mesh publish` 在這種工作階段裡仍然不套用其他機器，它的遠端套用沒有在這個情境驗證過。

### 修改登記表

| 指令 | 作用 |
|---|---|
| `mesh join <代號> --lan <位址或 none> [--user <名稱>]` | 在新機器或 `rebuilding` 的機器上執行。沒有 `~/.ssh/id_rsa4096_<主機名稱>_<年月>` 就產生一把，讀取 host key 與 Tailscale 位址，然後把機器設為 `active`。 |
| `mesh rotate start [--host --pub <檔案>]` | 加入 `next` 金鑰。使用者金鑰由工具產生；host key 要用 `--pub` 指定新公鑰。 |
| `mesh rotate finish [--host] [--force]` | `next` 改為 `current`，原本的 `current` 改為 `retired`。輪換使用者金鑰時，會先只用新金鑰連一次每個 peer，全部成功才寫入。 |
| `mesh retire <代號>` | 退役：狀態改為 `retired`，所有金鑰改為 `retired`。 |
| `mesh revoke <代號>` | 緊急撤銷：狀態改為 `revoked`，所有金鑰改為 `retired`，其 host key 在每台機器上被標成 `@revoked`。 |
| `mesh set <代號> <欄位>=<值>…` | 修改 `user`、`authorized_keys_file`、`hardened`、`addresses` 的欄位。值寫 `none` 代表 `null`。 |
| `mesh set policy <清單欄位>=<a,b,…>` | 修改 `policy` 的清單欄位。 |
| `mesh harden` | 只支援 macOS 與 Arch。把 `mesh sshd-config` 的內容裝成 `/etc/ssh/sshd_config.d/10-mesh-hardening.conf`，然後把本機的 `hardened` 設為今天。檔案已是最新、而且 `hardened` 已有日期時不做任何事。 |

每個修改指令都依同樣的流程執行：

1. 確認 `mesh/mesh.json.age` 沒有未提交的變更。
2. 執行 `git pull --ff-only`；用 `--no-pull` 可以略過。
3. 在記憶體裡修改，`revision` 加 1，重新驗證。
4. 列出差異（不含公鑰本身），等待確認（`--yes` 可以略過）。
5. 加密，確認解密後內容相同，再寫回並 commit。

`mesh harden` 在寫入登記表之前，先做這些事，全部用 `sudo`，密碼在終端機輸入：

1. 原檔存在時，先備份到 `~/.ssh/archive/10-mesh-hardening.conf.<時間>`。
2. 安裝新檔，執行 `sshd -t`。
3. 用 `sshd -T` 比對生效值：只接受 publickey、`policy` 的三組演算法、`AllowUsers` 與 host key。檔名以 `10-` 開頭，排在系統的 `99-archlinux.conf`、`100-macos.conf` 之前，因為 sshd 對同一個設定只採用第一次讀到的值；`sshd -T` 是最後的確認。
4. 第 2、3 步任一失敗，就還原成原檔（原本沒有就刪除），不重新載入。
5. Arch 執行 `systemctl reload sshd`。macOS 的 sshd 由 launchd 依連線啟動，新連線就會讀新設定。

Mac 在這個指令出現前就強化了，用的檔名是 `99-hardening.conf`。

### 發布

`main` 有分支保護規則，只接受 PR，直接 push 會被拒絕。修改指令只會 commit 到本機的 `main`，發布用 `mesh publish [--yes] [--no-apply]`：

1. chezmoi 原始碼必須在 `main`，而且登記表沒有未提交的變更。先執行 `git pull --ff-only`。
2. 本機有 `origin/main` 沒有的 commit 時，確認這些 commit 只改了 `mesh/mesh.json.age`，然後推到 `mesh/rev-<revision>`、用 `gh` 開 PR、以 merge commit 合併、刪除分支，再 `git pull`。沒有待發布的 commit 就跳過這一步，所以 publish 可以重跑。
3. 套用本機，再依序 ssh 到每台 `active` 的 peer，執行 `git pull --ff-only` 與 `mesh apply --yes`。Tailscale 別名連不上時改用 `-lan` 別名。
4. 每台都套用成功後，執行 `mesh verify`。

需要 `gh`，並且已經 `gh auth login`。`--no-apply` 只做第 1、2 步。

在 Windows 的 `ssh` 工作階段裡執行時，第 3 步之後的步驟會跳過，因為往外的 ssh 會卡住。遠端的 Windows 不受影響：ssh 進 Windows 的工作階段已提權，可以寫 `administrators_authorized_keys`。

### 新機器加入

在新機器上：

1. `chezmoi init` 時回答加入 mesh，讓它還原 age 私鑰並部署 `mesh`。
2. Tailnet Lock 開著時，在受信任的節點上執行 `tailscale lock sign <nodekey>`。被擋住的節點與它的 nodekey 列在 `tailscale lock status` 裡。
3. `mesh join <代號> --lan <位址或 none>`。
4. `mesh harden`。
5. `mesh publish`。PR 合併後，新機器套用自己，但其他機器的授權檔裡還沒有它的公鑰，所以從新機器連出去的套用會失敗。

接著在任一台已加入的機器上執行 `mesh publish`。這時沒有待發布的 commit，它會直接套用自己和其他每台機器，最後驗證。

