# SSH mesh 登記表

`mesh/mesh.json.age` 記錄 SSH mesh 裡每台機器的公開資訊：使用者名稱、位址、使用者公鑰、host 公鑰，以及整個 mesh 共用的政策。新機器加入或舊機器重建時，從這裡找到其他機器的公鑰，不必翻舊對話或去其他機器上查。

## 存放方式

- 檔案用 age 加密，收件者是 `age1pq1`（ML-KEM-768 + X25519），密文是 ASCII armor 格式。解密用的私鑰怎麼還原，見 AGENTS.md 的「Encryption (age)」一節。
- 登記表只放在 repo 裡。`.chezmoiignore` 排除了 `mesh/`，所以 `chezmoi apply` 不會把它放進 `$HOME`。
  - 讀：`chezmoi decrypt mesh/mesh.json.age`
  - 寫：`chezmoi encrypt`，這一步需要 age 1.3 以上的執行檔。
- 新機器還沒還原私鑰時，`apply` 不會碰到登記表，所以不會因為解不開而失敗。
- 只有 `mesh` 工具可以修改登記表（工具尚未實作）。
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

## 信任界線

age 只保證讀不到內容，不保證是誰寫的：只要拿到公開的收件者，任何人都能產生一份可以解密的新登記表。所以：

- `mesh apply` 套用前要列出這次新增和移除的公鑰，等使用者確認後才寫入。
- 每台機器只接受 `revision` 大於自己最後套用值的登記表。
