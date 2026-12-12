<p align="center">
  <img src="./assets/readme/hero.svg" width="100%" alt="dotfiles：一份 chezmoi 原始碼套用到 macOS、Linux、Windows，三台機器之間以只接受金鑰的 SSH 互連">
</p>

用 [chezmoi](https://www.chezmoi.io/) 管理開發環境。同一份原始碼在 Linux（Debian 系與 Arch）、macOS、native Windows 上裝出對應的 shell、提示字元、套件與編輯器；加入 SSH mesh 的機器之間，只用金鑰互相登入。

[安裝](#安裝) · [SSH mesh](#ssh-mesh) · [日常使用](#日常使用) · [Agent 工作流程](#agent-工作流程) · [測試](#測試)

## 裝出來的環境

| | Linux（Debian 系）/ macOS | Arch 家族（omarchy、純 Arch） | Windows |
|---|---|---|---|
| Shell | zsh + Oh My Zsh | zsh + Oh My Zsh；omarchy 上另載入其 `env-bootstrap` | PowerShell 7 |
| Prompt | Powerlevel10k | Powerlevel10k | oh-my-posh（powerlevel10k_rainbow） |
| 補全／建議 | zsh-autosuggestions + zsh-syntax-highlighting | 同左 | PSReadLine（內建） |
| 模糊搜尋 | fzf + fzf-tab | fzf + fzf-tab | fzf + PSFzf |
| 套件 | apt（前置）+ Homebrew | pacman（不裝 Homebrew） | winget |
| 版本管理 | mise | mise（pacman） | mise |
| neovim | mise 釘版本 + LazyVim starter | pacman 的 neovim；omarchy 沿用出廠的 LazyVim 設定，純 Arch clone LazyVim starter | mise 釘版本 + LazyVim starter |
| SSH mesh | `mesh` 啟動器 | `mesh` 啟動器 | pwsh profile 的 `mesh` 函式 |

---

## 安裝

### Linux / macOS

安裝腳本要用 curl 下載，而沒有任何腳本會裝它，所以先確認 curl 存在：

```bash
command -v curl || { sudo apt-get update && sudo apt-get install -y curl; }
sh -c "$(curl -fsLS https://raw.githubusercontent.com/gn00678465/dotfiles/main/init.sh)"
```

安裝過程會問這些：

| 時機 | 問什麼 |
|---|---|
| `chezmoi init` | 是否加入 SSH mesh（預設加入） |
| `run_before_00-age-identity` 還原 age 私鑰（僅加入 mesh 的機器） | 解開私鑰的密碼短語 |
| `run_onchange_before_05-wsl-user-runtime-dir` 開 systemd linger（僅 WSL） | `sudo` 密碼 |
| `run_onchange_before_10-install-packages` 裝套件 | `sudo` 密碼 |
| `run_once_before_20-install-homebrew` 裝 Homebrew | `sudo` 密碼（快取通常還在） |
| `run_after_default-shell` 改登入 shell | **你自己的**密碼（`chsh` 是 setuid，不是 sudo） |

### Windows

前置條件只有 **winget**（Windows 11 內建的「應用程式安裝程式」）。PowerShell 7、Git、chezmoi 都由 `init.ps1` 自己裝。

1. **先開「開發人員模式」**（設定 > 系統 > 開發人員專用）。chezmoi 會在 `~/.claude/skills` 底下建 symlink，一般帳號沒有這個權限，apply 會失敗。`init.ps1` 會先探測並提醒，但不會自己改這個設定。
2. 執行：

   ```powershell
   irm https://raw.githubusercontent.com/gn00678465/dotfiles/main/init.ps1 | iex
   ```

3. 裝完**開一個新的 PowerShell 7 視窗**：profile 是在這次 apply 才寫進去的。

<details>
<summary>Windows 上的檔案落點</summary>

這些路徑是各工具自己的規定，不是這個 repo 選的：

| | 路徑 |
|---|---|
| PowerShell 設定（chezmoi 管的本體） | `~\.config\powershell\profile.ps1` |
| pwsh 真正載入的 profile | `$PROFILE.CurrentUserAllHosts`，只有一行 loader |
| Neovim 設定 | `%LOCALAPPDATA%\nvim` |
| Neovim 資料／狀態 | `%LOCALAPPDATA%\nvim-data` |
| uv | `%APPDATA%\uv\uv.toml` |
| mise（全域） | `~\.config\mise\config.toml`（與 POSIX 相同） |

細節與依據見 [`docs/research/windows-native-support.md`](docs/research/windows-native-support.md)。

</details>

### 安裝指定 branch（測試用）

URL 和 `--branch` 要用同一個 branch 名，這樣跑的是該 branch 自己的安裝腳本：

```bash
sh -c "$(curl -fsLS https://raw.githubusercontent.com/gn00678465/dotfiles/<branch>/init.sh)" -- --branch <branch>
```

```powershell
& ([scriptblock]::Create((irm https://raw.githubusercontent.com/gn00678465/dotfiles/<branch>/init.ps1))) -Branch <branch>
```

不帶 `--branch` 就是遠端預設 branch（main）。裝完後 `chezmoi update` 會一直追那個 branch；branch 合併刪除後要回 main：`chezmoi cd && git checkout main`。已經裝過的機器重跑安裝腳本不會重新 clone，`--branch` 會被忽略。

<details>
<summary>Arch 家族：omarchy 與純 Arch</summary>

和其他 Linux 用同一行 `init.sh`。發行版由 `/etc/os-release` 判斷：`ID=arch`，或 `ID_LIKE` 含 `arch`，就走 pacman，不裝 Homebrew。ISO 安裝的 omarchy 是 `ID=omarchy`、`ID_LIKE=arch`；omarchy 的 WSL 映像與純 Arch 是 `ID=arch`。omarchy 與純 Arch 套到的是同一份設定，差別只在 neovim，由執行時的 `pacman -Q omarchy-nvim` 決定，見下方。

**安裝時依序會遇到的提示：**

| 時機 | 做什麼 | 問什麼 |
|---|---|---|
| `chezmoi init` | 決定這台是否加入 SSH mesh | 是否加入（只在有終端機時問；沒有終端機時預設加入） |
| `run_before_00-age-identity` | 加入 mesh 時，從 `key.txt.age` 還原 age 私鑰 | passphrase，最多三次 |
| `run_onchange_before_05-wsl-user-runtime-dir` | 只在 WSL 且有 systemd 時執行，開啟 `loginctl enable-linger` | `sudo` 密碼 |
| `run_onchange_before_10-install-packages` | 裝 `zsh git curl base-devel` | `sudo` 密碼 |
| `run_onchange_before_30-install-pacman-packages` | 裝 `mise fzf git-lfs ripgrep fd lazygit tree-sitter-cli age uv neovim` | `sudo` 密碼（快取通常還在） |
| `run_after_default-shell` | 把登入 shell 改成 zsh | **你自己的**密碼 |

以 root 執行時不經過 `sudo`。已經裝好的套件會先用 `pacman -Q` 跳過，全部都在時不會問密碼。之後的 `run_after_` 腳本用 mise 裝 cc-statusline、apm-go、gitleaks，並執行 `git lfs install`，不會再問問題。

**只用 `pacman -S --needed --noconfirm`，不做 `-Sy` 或 `-Syu`。** `-Sy` 之後接 `-S` 會進入 Arch 不支援的部分升級狀態；`-Syu` 則會讓套用 dotfiles 順便升級整台機器。代價是資料庫過期或從未同步時，`-S` 會失敗。這時腳本會停下來，印出可能的原因並指向這一節。

**全新的 Arch 要先更新系統。** 官方 WSL 映像（`wsl --install archlinux`）沒有 pacman 同步資料庫，不先更新就會停在第一支安裝腳本。以 root 執行：

```sh
pacman -Syu
```

若映像的金鑰環是空的（`-Syu` 報簽章或 keyring 錯誤），先初始化再更新：

```sh
pacman-key --init
pacman-key --populate archlinux
pacman -Syu
```

omarchy 用它自己的 *Update > Omarchy* 更新，不需要手動下 pacman。

更新完重跑同一行 `init.sh` 或 `chezmoi apply`。套件腳本是 `run_onchange_`：失敗不會被記成完成，下次 apply 會再試；成功之後只有清單改變才會再跑。

WSL 映像預設只有 root。以 root 執行 `init.sh` 可以直接安裝。要改用一般使用者，先以 root 建好使用者與 sudo，再以該使用者執行 `init.sh`：

```sh
pacman -S --needed sudo
useradd -m -G wheel <name>
passwd <name>
echo '%wheel ALL=(ALL:ALL) ALL' > /etc/sudoers.d/10-wheel
printf '[user]\ndefault=%s\n' <name> >> /etc/wsl.conf
# 在 Windows 執行 wsl --shutdown，重開後就是 <name>
```

**neovim。** 兩邊都是 pacman 的 `neovim`，不套用 `versions.toml` 的版本，也不跑 neovim 更新檢查。

- omarchy（有 `omarchy-nvim`）：`~/.config/nvim` 沿用 omarchy 出廠的 LazyVim 設定，這個 repo 只把 `lua/plugins/completion.lua` 疊上去，不備份、不搬動原有目錄。
- 純 Arch（沒有 `omarchy-nvim`）：`50-neovim` 把既有的 `~/.config/nvim` 等目錄搬到 `.bak`，再 clone LazyVim starter，與 Debian 相同。

**zsh。** `~/.zshrc` 與 `~/.zprofile` 不執行 `brew shellenv`，改為載入 omarchy 的 `env-bootstrap`，所以 `OMARCHY_PATH` 與 `omarchy-*` 指令在 zsh 和 ssh 登入裡照常可用。omarchy 只能在 bash 用的 `rc` 不載入。純 Arch 沒有這個檔案，這兩行不做任何事。

**git。** `~/.config/git/config` 由這個 repo 全檔接管。omarchy 安裝時寫入的 alias 與 `init.defaultbranch=master` 會被取代；`omarchy reinstall configs` 不會碰這個檔案。

**加入 SSH mesh。** 步驟和其他平台相同（見 [SSH mesh](#ssh-mesh)），Arch 上另外要注意兩件事：

- 這個 repo 不安裝 openssh。`mesh harden` 需要 sshd 已經裝好，並由 systemd 管理，因為它用 `systemctl reload sshd` 重新載入。沒有 sshd 的話先執行：

  ```sh
  sudo pacman -S --needed openssh
  sudo systemctl enable --now sshd
  ```

- ISO 安裝的 omarchy 會啟用 ufw，預設拒絕所有連入。mesh 工具不會修改防火牆。Tailscale 位址不用另外加規則就能連，區網別名（`<代號>-lan`）則要自己放行 22/tcp：

  ```sh
  sudo ufw allow from <區網網段> to any port 22 proto tcp
  ```

**終端機（選配）。** omarchy 4 預設用 foot，官方同時支援 Alacritty、Ghostty 與 Kitty。四種都有出廠設定（`~/.config/<name>`），切換主題時也會一起套用。想要 GPU 加速和內建的字型、連字處理，可以選 Ghostty；foot 比較輕，也是預設值。要更換時用 omarchy 自己的機制，以一般使用者執行：

```sh
sudo pacman -S ghostty
omarchy-default-terminal ghostty
```

`ghostty` 在官方 `extra` 套件庫，不是 AUR。也可以從選單操作：*Install > Package* 安裝，*Setup > Default > Terminal* 切換；選單只列出已安裝的終端機。切換改的是 `xdg-terminal-exec` 的預設項目，omarchy 的視窗規則與主題會跟著套用。

這個 repo 不安裝終端機，也不管理它的設定。換不換都不影響 `chezmoi apply` 的結果，你的終端機設定也不會被覆蓋。

</details>

---

## SSH mesh

加入 mesh 的機器之間，SSH 只接受金鑰登入：

- 使用者金鑰是 RSA 4096，簽章用 `rsa-sha2-512`；host key 也只用 `rsa-sha2-512`。
- 金鑰交換只用 `mlkem768x25519-sha256` 與 `sntrup761x25519-sha512@openssh.com`。
- sshd 關掉密碼登入，授權檔裡每把公鑰都限定來源只能是區網與 Tailscale 網段。

每台機器的公鑰、位址與共用政策記在加密的登記表 `mesh/mesh.json.age`。收件者是後量子的 `age1pq1` 金鑰；登記表只放在 repo 裡，`chezmoi apply` 不會把它放進 `$HOME`。設定檔不手寫，一律由 `mesh` 工具依登記表產生。

<p align="center">
  <img src="./assets/readme/mesh-workflow.svg" width="100%" alt="新機器加入 SSH mesh 的四個步驟：mesh join、mesh harden、mesh publish、mesh verify">
</p>

### 新機器加入

`chezmoi init` 時回答加入 mesh，讓它還原 age 私鑰並部署 `mesh`。Tailnet Lock 開著時，先在受信任的節點上執行 `tailscale lock sign <nodekey>`。然後在新機器上：

```sh
mesh join <代號> --lan <位址或 none>
mesh harden
mesh publish
```

新機器發布時，其他機器的授權檔裡還沒有它的公鑰，所以它連不出去。接著在任一台已加入的機器上再執行一次 `mesh publish`：沒有待發布的 commit 時，它只會套用每台機器，最後驗證。

`mesh verify` 實際連線每個別名，檢查金鑰交換、host key 演算法、host key 釘選、公鑰登入，以及對方是否只接受金鑰。輸出長這樣（位址省略）：

```text
$ mesh verify
通過  omarchy       <Tailscale 位址>
通過  omarchy-lan   <區網位址>
通過  win           <Tailscale 位址>
通過  win-lan       <區網位址>
全部通過。
```

### 常用指令

| 指令 | 作用 |
|---|---|
| `mesh status` | 列出登記表、本機最後套用的 revision，以及待套用的變更。 |
| `mesh apply` | 依登記表改寫本機的 SSH 設定與授權檔。寫入前列出新增和移除的公鑰並等待確認，任何一步失敗就還原。 |
| `mesh harden` | 安裝 sshd 強化設定，先用 `sshd -t` 檢查語法、再用 `sshd -T` 比對生效值，失敗就還原原檔。 |
| `mesh publish` | 把登記表的 commit 推成 PR 並合併，再 ssh 到每台機器套用，最後執行 `mesh verify`。可以重跑。 |
| `mesh verify` | 連線每個別名，確認政策真的生效。 |

金鑰輪換、退役、撤銷與登記表結構見 [`docs/mesh-registry.md`](docs/mesh-registry.md)。

### 限制

- `main` 只接受 PR，`mesh publish` 需要已登入的 `gh`。它只發布改到 `mesh/mesh.json.age` 的 commit，夾帶其他檔案就拒絕。
- `mesh harden` 只支援 macOS 與 Arch；Windows 的 sshd 要手動強化。
- 在 Windows 的 ssh 工作階段裡執行 `mesh publish`，不會套用其他機器，因為往外的 ssh 會卡住。從其他機器套用 Windows 不受影響。
- 不加入 mesh 的機器（`chezmoi init` 時回答否）不還原 age 私鑰，也不部署 `mesh`。

---

## 日常使用

```bash
chezmoi diff                 # 看會改什麼
chezmoi apply                # 套用
chezmoi add ~/.p10k.zsh      # 跑完 p10k configure 後把結果收回 repo
chezmoi update               # git pull + apply（追目前 checkout 的 branch）
chezmoi cd                   # 進 source dir；git checkout <branch> 後 exit 再 chezmoi apply
chezmoi apply --refresh-externals   # 強制重抓 external
```

### 本機專屬的 zsh 設定

chezmoi 完整管理 `~/.zshrc`。`chezmoi apply` 與 `chezmoi update` 會覆寫直接寫在 `~/.zshrc` 裡的內容。只有一台電腦需要的設定，請寫在 `~/.zshrc.local`。chezmoi 不管理這個檔案。

- `~/.zshrc` 最後才載入這個檔案，所以它可以覆寫 alias、環境變數與 `POWERLEVEL9K_*` 設定。
- 它不能修改 `plugins=()` 或 `ZSH_THEME`。Oh My Zsh 在載入這個檔案之前就已讀取這兩個值。
- 不要在這個檔案裡輸出文字。啟動時有輸出，p10k 會顯示 console output 警告。
- 檔案不存在時不會產生錯誤。

在 Claude Code 裡執行的指令也走 zsh，但模型是照 bash 的語意寫指令。所以只有在 Claude Code 裡（環境變數 `CLAUDECODE` 存在時），`~/.zshrc` 才會讓 zsh 的行為接近 bash：沒加引號的 `$var` 會拆字、`=====` 不會被當成 `=指令` 展開、沒有匹配的萬用字元原樣傳給指令。一般終端機的 zsh 維持預設值。要關掉，在 `~/.zshrc.local` 寫回 `unsetopt SH_WORD_SPLIT; setopt EQUALS NOMATCH`。

<details>
<summary>mise 管理的 CLI：apm-go 與 gitleaks</summary>

`run_after_56-apm-go` 以 mise 安裝 [apm-go](https://github.com/gn00678465/apm-go)，在全域的 `~/.config/mise/config.toml` 寫入：

```toml
[tools]
"github:gn00678465/apm-go" = { version = "0.4", prerelease = true }

[settings]
minimum_release_age_excludes = ["github:gn00678465/apm-go"]
```

0.4 目前只有 prerelease，所以要 `prerelease = true`；加進 `minimum_release_age_excludes` 是讓剛發布的版本不被 mise 預設的 24 小時延遲擋掉。清單裡原本的值會保留，已經有 apm-go 時不會重複加入。版本前綴在 `.chezmoitemplates/versions.toml` 的 `apmGo`。

`run_after_57-gitleaks` 以 mise 的 aqua backend 安裝 [gitleaks](https://github.com/gitleaks/gitleaks)（secret 掃描），在全域的 `~/.config/mise/config.toml` 寫入：

```toml
[tools]
"aqua:gitleaks/gitleaks" = "8.30.1"
```

版本在 `.chezmoitemplates/versions.toml` 的 `gitleaks`。

</details>

<details>
<summary>neovim 版本提醒</summary>

neovim 釘在 `.chezmoitemplates/versions.toml` 的版本（Arch 家族除外，那裡跟著 pacman）。`chezmoi apply` 與 `chezmoi update` 的最後會跑 `run_after_90-neovim-update-check`，上游有更新的 stable 版時提醒你：

- apply 的輸出裡每次都印一行 `chezmoi: neovim X is available (pinned Y ...)`。
- 系統通知**每個上游版本只跳一次**：macOS 用 `osascript`，Linux 桌面用 `notify-send`，WSL 與 Windows 用 Windows 的 toast。沒有桌面（ssh、headless）時只有那一行輸出。
- 網路查詢一天最多一次；查不到就安靜地略過，不會讓 apply 失敗。

腳本只提醒，不會改 pin。要升級就改 `versions.toml` 的 `neovim`，並依 `run_before_50-neovim.sh.tmpl` 註解所說，先看過 nvim-treesitter `main` 與 LazyVim 的需求。狀態存在 `~/.local/state/chezmoi-neovim-check/`（Windows 是 `%LOCALAPPDATA%\chezmoi-neovim-check\`），刪掉這個目錄就會再通知一次。

</details>

---

## Agent 工作流程

這個 repo 也裝 agent 的全域指令（`~/.claude/CLAUDE.md`、`~/.codex/AGENTS.md`）與共用的 skill（`~/.agents/skills/`）。

`research` skill 把查資料的工作交給 `researcher` subagent。Claude Code 的 subagent 定義在 `~/.claude/agents/researcher.md`，Codex 的在 `~/.codex/agents/researcher.toml`；兩份的指令都來自 `.chezmoitemplates/research-protocol.md`。Codex 從 `~/.agents/skills/` 讀取同一份 skill，以 `$research` 叫用。

---

## 測試

```bash
tests/run.sh L2 L3 L11       # 依層選擇；不帶參數跑全部
python3 tests/mesh_test.py   # mesh 工具，用拋棄式金鑰，不讀真實的 ~/.ssh
```

各層檢查什麼、哪些需要 WSL 或沙箱，見 [`AGENTS.md`](AGENTS.md) 的 Tests 一節與 [`tests/sandbox/README.md`](tests/sandbox/README.md)。
