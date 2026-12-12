# L11 — Windows 側的內容 oracle。
#
# 這一層誕生時 POSIX 有 L10 對 base ref 逐位元組比對（移植期間的回歸比較器，移植
# 封存後已移除）；Windows 沒有 base ref 可比，於是原本只剩三個程序，而它們
# 結構上都不可能因為內容改變而失敗：
#   L2 比的是一份手列的子字串清單；
#   L7 把 %LOCALAPPDATA%/%ProgramFiles% 重導向到空沙盒，看不到 PATH 與套件清單；
#   L8 比的是「真實 Windows 渲染 vs 模擬渲染」——同一份來源的兩次渲染，內容改了
#      兩邊會一起改。
# 獨立驗證連續四輪都在這個缺口裡找到**第一次出現**的實例（不是既有問題的小變形），
# 那是「機制缺一塊」而不是「缺陷尾巴在收斂」的徵狀。
#
# 這一層補的是那個機制，分三種斷言，強度不同，各自標明：
#
#   A. 跨平台等價（真 oracle）：POSIX 與 Windows 的同一份共用內容必須逐位元組相同。
#   B. 跨 arch 等價（真 oracle）：腳本不依賴 arch，兩個 arch 的渲染必須相同。
#   C. golden 快照（**只是變更偵測器，不是正確性 oracle**）：Windows 專屬產物的
#      渲染結果釘在 tests/golden/render/ 下。它證明的是「沒有人在沒被看見的情況下
#      改了內容」，不證明內容是對的——正確性來自其他層。更新 golden 一定會出現在
#      diff 裡，那正是重點。

# ---------- A. 跨平台等價：同一份共用內容的兩個落點 ----------
# 這兩對各自是「一行 includeTemplate 同一個 partial」，所以內容本來就該一模一樣。
# 少了這條，Windows 那一份可以被整個換掉而不被任何測試發現。
# `|| true` 會讓 cm 失敗時留下一個空檔，而 cmp 認為兩個空檔相等 —— 斷言就恆真了。
# 所以這裡取完內容一定要檢查它非空；取不到就是失敗，不是「兩邊都沒有所以相等」。
_render_to() { # os target outfile label
    if ! cm "$1" cat "$TMP/dest-$1/$2" > "$3" 2>/dev/null; then
        _fail "$4：取得 $1 的 $2" "chezmoi cat 失敗"
        return 1
    fi
    if [ ! -s "$3" ]; then
        _fail "$4：$1 的 $2 非空" "取到的是空內容 —— 空比空會恆真"
        return 1
    fi
    return 0
}

_pair_check() { # label posix-target windows-target
    _render_to linux "$2" "$TMP/pair-posix" "$1" || return 0
    _render_to windows "$3" "$TMP/pair-win" "$1" || return 0
    assert_bytes_eq "$1：POSIX 與 Windows 的落點內容逐位元組相同" \
        "$TMP/pair-posix" "$TMP/pair-win"
}
_pair_check "nvim completion plugin" \
    ".config/nvim/lua/plugins/completion.lua" \
    "AppData/Local/nvim/lua/plugins/completion.lua"
_pair_check "uv 設定" \
    ".config/uv/uv.toml" \
    "AppData/Roaming/uv/uv.toml"

# ---------- B. 跨 arch 等價 ----------
# 安裝腳本與 profile 都不該依賴 arch。唯一依賴 arch 的是 external（asset 名稱），
# 那個由 L5 逐平台釘住。
_arch_pair() { # os-a os-b path label
    _render_to "$1" "$3" "$TMP/arch-a" "$4" || return 0
    _render_to "$2" "$3" "$TMP/arch-b" "$4" || return 0
    assert_bytes_eq "$4：$1 與 $2 的渲染相同（腳本不該依賴 arch）" "$TMP/arch-a" "$TMP/arch-b"
}
for _s in 00-age-identity.ps1 30-install-winget-packages.ps1 35-install-ps-modules.ps1 \
          40-git-lfs.ps1 50-neovim.ps1 55-cc-statusline.ps1 56-apm-go.ps1 57-gitleaks.ps1 \
          60-pwsh-profile.ps1 90-neovim-update-check.ps1; do
    _arch_pair windows windows-arm64 ".chezmoiscripts/$_s" "$_s"
done
_arch_pair windows windows-arm64 ".config/powershell/profile.ps1" "profile.ps1"
_arch_pair linux linux-arm64 ".chezmoiscripts/00-age-identity.sh" "00-age-identity.sh"
_arch_pair linux linux-arm64 ".chezmoiscripts/50-neovim.sh" "50-neovim.sh"
_arch_pair linux linux-arm64 ".chezmoiscripts/55-cc-statusline.sh" "55-cc-statusline.sh"
_arch_pair linux linux-arm64 ".chezmoiscripts/56-apm-go.sh" "56-apm-go.sh"
_arch_pair linux linux-arm64 ".chezmoiscripts/57-gitleaks.sh" "57-gitleaks.sh"
_arch_pair linux linux-arm64 ".chezmoiscripts/90-neovim-update-check.sh" "90-neovim-update-check.sh"

# ---------- B2. Arch 家族等價----------
# omarchy（ID=omarchy + ID_LIKE=arch）與 arch（ID=arch）在 platform.toml 之後必須
# 完全一樣：受管的 zsh 檔案與 50-neovim 都不得再分辨兩者。
for _t in .zshrc .zprofile .chezmoiscripts/50-neovim.sh; do
    _arch_pair arch omarchy "$_t" "${_t}（arch 家族）"
done
unset _t

# ---------- C0. brew 平台的 50-neovim golden----------
# 50-neovim 的模板改成兩段（mise 段只在 brew 平台、starter 段共用）之後，Debian 與
# macOS 的渲染必須逐位元組不變。三份 golden 都是改動前（base
# 4e6f13c）的渲染：linux、darwin-arm64（/opt/homebrew）、darwin-amd64（/usr/local）。
# linux-arm64 由上面 B 段的跨 arch 等價涵蓋。
# 渲染結果含 versions.toml 的 neovim pin，所以 bump pin 時這三份要一起重新產生
# （0.12.5 → 0.12.6 時重產過，diff 只有版本號那兩行）。
for _os in linux darwin-arm64 darwin-amd64; do
    _g="$GOLDEN/render/$_os"
    if [ ! -f "$_g/50-neovim.sh" ]; then
        _fail "golden 存在：$_os/50-neovim.sh" "$_g/50-neovim.sh 不存在"
    else
        _render_to "$_os" ".chezmoiscripts/50-neovim.sh" "$TMP/render-$_os-50-neovim.sh" "golden $_os/50-neovim.sh" \
            && assert_bytes_eq "golden：50-neovim.sh 的 $_os 渲染與改動前相同（S6）" \
                "$_g/50-neovim.sh" "$TMP/render-$_os-50-neovim.sh"
    fi
    assert_eq "golden/render/$_os 的檔案集合" \
        "$(printf '50-neovim.sh\n')" \
        "$(ls "$_g" 2>/dev/null | LC_ALL=C sort)"
done
unset _os _g

# ---------- C. Windows 專屬產物的 golden 快照 ----------
# 涵蓋的是 Windows 專屬的檔案。跨平台共用的部分由上面的 A 負責，POSIX 專屬的
# 腳本內容由 L2 的具名斷言釘住，不重複。
_GOLDEN_RENDER="$GOLDEN/render/windows"
for _t in .chezmoiscripts/00-age-identity.ps1 \
          .chezmoiscripts/30-install-winget-packages.ps1 \
          .chezmoiscripts/35-install-ps-modules.ps1 \
          .chezmoiscripts/40-git-lfs.ps1 \
          .chezmoiscripts/50-neovim.ps1 \
          .chezmoiscripts/55-cc-statusline.ps1 \
          .chezmoiscripts/56-apm-go.ps1 \
          .chezmoiscripts/57-gitleaks.ps1 \
          .chezmoiscripts/60-pwsh-profile.ps1 \
          .chezmoiscripts/90-neovim-update-check.ps1 \
          .config/powershell/profile.ps1; do
    _name=$(basename "$_t")
    if [ ! -f "$_GOLDEN_RENDER/$_name" ]; then
        _fail "golden 存在：$_name" "$_GOLDEN_RENDER/$_name 不存在（新增 Windows 產物時要一起加 golden）"
        continue
    fi
    _render_to windows "$_t" "$TMP/render-$_name" "golden $_name" || continue
    assert_bytes_eq "golden：$_name 的 Windows 渲染沒有悄悄改變" \
        "$_GOLDEN_RENDER/$_name" "$TMP/render-$_name"
done

# golden 檔案不可以多也不可以少 —— 否則刪掉一支 Windows 腳本連同它的 golden 就沒人發現。
assert_eq "golden/render/windows 的檔案集合" \
    "$(printf '00-age-identity.ps1\n30-install-winget-packages.ps1\n35-install-ps-modules.ps1\n40-git-lfs.ps1\n50-neovim.ps1\n55-cc-statusline.ps1\n56-apm-go.ps1\n57-gitleaks.ps1\n60-pwsh-profile.ps1\n90-neovim-update-check.ps1\nprofile.ps1\n')" \
    "$(ls "$_GOLDEN_RENDER" 2>/dev/null | LC_ALL=C sort)"

unset _s _t _name _GOLDEN_RENDER

# ---------- C2. Arch 專屬產物的 golden 快照----------
# Arch 的 .zshrc/.zprofile 是唯一與 linux 不同的受管檔案：brew shellenv 換成
# omarchy 的 env-bootstrap。與 C 同一種強度：變更偵測器，不是正確性 oracle；
# 「在 omarchy 上真的找得到 omarchy-*」由 L9 證明。
_GOLDEN_ARCH="$GOLDEN/render/arch"
for _pair in ".zshrc|zshrc" ".zprofile|zprofile"; do
    _t=${_pair%%|*}; _name=${_pair##*|}
    if [ ! -f "$_GOLDEN_ARCH/$_name" ]; then
        _fail "golden 存在：arch/$_name" "$_GOLDEN_ARCH/$_name 不存在"
        continue
    fi
    _render_to arch "$_t" "$TMP/render-arch-$_name" "golden arch/$_name" || continue
    assert_bytes_eq "golden：$_t 的 arch 渲染沒有悄悄改變" \
        "$_GOLDEN_ARCH/$_name" "$TMP/render-arch-$_name"
    _c=$(cat "$TMP/render-arch-$_name")
    assert_contains "arch / $_t 載入 omarchy 的 env-bootstrap（M6）" "$_c" 'default/bash/env-bootstrap'
    assert_not_contains "arch / $_t 不載入 bash 專用的 default/bash/rc（M7）" "$_c" 'default/bash/rc'
    assert_contains "arch / $_t 讀 /etc/omarchy.conf（dev 模式的 OMARCHY_PATH）" "$_c" '/etc/omarchy.conf'
done
# 50-neovim 的 Arch 渲染：同一種強度的變更偵測器。
# 執行期行為（跳過 vs. 備份 + clone）由 L7 的 S8/S9 證明，真實機器由 L9 證明。
if [ ! -f "$_GOLDEN_ARCH/50-neovim.sh" ]; then
    _fail "golden 存在：arch/50-neovim.sh" "$_GOLDEN_ARCH/50-neovim.sh 不存在"
else
    _render_to arch ".chezmoiscripts/50-neovim.sh" "$TMP/render-arch-50-neovim.sh" "golden arch/50-neovim.sh" \
        && assert_bytes_eq "golden：50-neovim.sh 的 arch 渲染沒有悄悄改變" \
            "$_GOLDEN_ARCH/50-neovim.sh" "$TMP/render-arch-50-neovim.sh"
fi
assert_eq "golden/render/arch 的檔案集合" \
    "$(printf '50-neovim.sh\nzprofile\nzshrc\n')" \
    "$(ls "$_GOLDEN_ARCH" 2>/dev/null | LC_ALL=C sort)"
unset _pair _t _name _c _GOLDEN_ARCH

# ---------- D. 不經 chezmoi 算繪的兩支 Windows 檔案 ----------
# L11-C 只涵蓋「chezmoi 會渲染的東西」。init.ps1 是自舉腳本（使用者直接 irm | iex
# 執行，不經 chezmoi），sandbox 探針同理，兩者都落在這個機制的邊界之外，而它們正好
# 是最不受控的環境裡執行的程式碼。這裡不做 golden 快照（它們不是模板，git 本來就
# 追得到），改成把「它們必須做到的事」寫成斷言。
_init=$(cat "$REPO/init.ps1")

# 自舉的三個套件缺一不可：沒有 git 就 clone 不了、沒有 pwsh 7 chezmoi 跑不了 .ps1、
# 沒有 chezmoi 就什麼都不會發生。supply-chain 那一層只驗「列出來的 ID 解析得到」，
# 少了一個它不會失敗。
for _pair in "Microsoft.PowerShell|pwsh" "Git.Git|git" "twpayne.chezmoi|chezmoi"; do
    _id=${_pair%%|*}; _cmd=${_pair##*|}
    assert_contains "init.ps1 會自舉 $_id" "$_init" "Install-IfMissing -Id '$_id'"
    assert_contains "init.ps1 用 $_cmd 判斷 $_id 是否已存在" "$_init" "-Command '$_cmd'"
done
assert_contains "init.ps1 clone 的是正確的 GitHub 帳號" "$_init" "chezmoiArgs += 'gn00678465'"
assert_contains "init.ps1 會在 symlink 權限不足時警告" "$_init" 'if (-not $symlinkOk)'
assert_contains "init.ps1 的 symlink 警告有指出開發人員模式" "$_init" "Developer"

# sandbox 探針是 M12 與 symlink 權限唯一的量測工具；它悄悄少掉一項檢查，
# 我們會拿到一份看起來通過、實際上沒問過那個問題的結果。
_probe=$(cat "$REPO/tests/sandbox/_probe.ps1")
assert_contains "sandbox 探針會問 M12（treesitter parser 編不編得出來）" "$_probe" "nvim-treesitter builds a parser"
assert_contains "sandbox 探針會檢查 symlink" "$_probe" "claude skills symlinks"
assert_contains "sandbox 探針會檢查 zsh 專屬檔案沒有落地" "$_probe" "zsh-only files did NOT land"
# 「每個工具都要被檢查到」這條義務後來換了形狀：不再逐一問「在不在 PATH 上」
# （那組檢查修不好，已移除），改成問「套件裝了沒」。清單的完整性由下面那條
# 「探針的套件清單與 30-install-winget-packages 完全相同」守住，比原本寫死十個名字強：
# 產品加了套件而探針漏掉，那一條會紅。

# 遠端模式：使用者要能在任何一台有 Sandbox 的機器上，不經 prepare.sh、不對應資料夾，
# 用一行 irm 跑完 L9。這幾條釘的是那條路徑上「少一項就整個模式失效」的義務。
assert_contains "sandbox 探針收 -Branch（名稱與 init.ps1 對齊）" "$_probe" 'param([string] $Branch)'
assert_contains "遠端模式讓 chezmoi 自己 clone 指定分支" "$_probe" "'--branch', \$Branch"
assert_contains "遠端模式 clone 的是正確的 GitHub 帳號" "$_probe" "'gn00678465'"
assert_contains "遠端模式改從 chezmoi source-path 取來源樹" "$_probe" 'chezmoi source-path'
assert_contains "沒有對應 C:\out 時輸出改寫到桌面" "$_probe" 'Desktop\chezmoi-probe'
assert_contains "結尾把 results.tsv 全文印到主控台（Sandbox 關掉就沒了）" "$_probe" 'results.tsv (full)'
# 寫死的輸出路徑只要留一個，桌面那條退路就有一半是假的：transcript 或 treesitter.log
# 會照樣寫去 C:\out，而那個目錄在遠端模式下根本不存在。
assert_not_contains "探針裡沒有寫死的 C:\out 輸出路徑" "$_probe" "'C:\out\\"

# 以下四條全部來自 L9 的第一次真實執行。
#
# 最重的一條是 Get-Content：探針的 $ErrorActionPreference 是 'Continue'，所以
# 檔案不存在時 Get-Content 是**非終止**錯誤，變數拿到 $null；而 PowerShell 的
# $null -match 與 $null -notmatch **兩個都回 $false**。於是「codex config.toml 有
# 受管的 [tui] key」這條在整個 apply 一個檔案都沒落地的情況下回報 PASS。
# 那次執行裡它就是這樣騙過去的（本機以 5.1 實測重現）。這是 L9 最不該有的失效模式：
# 探針宣稱看到了它其實沒看到的東西。
_probe_unguarded=$(grep -n 'Get-Content' "$REPO/tests/sandbox/_probe.ps1" | grep -v -- '-ErrorAction Stop' || true)
assert_eq "探針裡每一處 Get-Content 都帶 -ErrorAction Stop（缺檔要炸，不是回 \$null）" \
    "" "$_probe_unguarded"

assert_contains "chezmoi 失敗時，FAIL 的 detail 要帶 chezmoi 輸出的尾段" "$_probe" 'Get-OutputTail'
assert_contains "結尾要印出 treesitter.log（遠端模式關掉就沒了）" "$_probe" 'treesitter.log (tail'
assert_contains "主控台編碼統一成 UTF-8（winget 的輸出是 UTF-8，5.1 預設用 ANSI 代碼頁解）" \
    "$_probe" '[Console]::OutputEncoding'

# L9 執行期間必須是可觀察的，PATH 判定必須讀 registry。
# 兩者都來自遠端模式的實際操作 —— 前者讓操作者分不出「還在跑」與「卡死」，
# 後者讓十個裝好的工具全部被誤報成 not found。
assert_contains "子程序輸出邊收邊印，不是整段收完才印" "$_probe" 'Invoke-Streamed'
assert_contains "長步驟開始前先報「正在做什麼、預期多久」" "$_probe" 'probe: this usually takes'
assert_contains "treesitter 那段等待中要有心跳，不能整段靜止" "$_probe" 'still building'
assert_contains "PATH 判定用有 scope 的 GetEnvironmentVariable，不經 registry provider" \
    "$_probe" "[Environment]::GetEnvironmentVariable('Path', \$scope)"
assert_contains "Machine 與 User 兩個範圍都讀" "$_probe" "@('Machine', 'User')"

# L9 第三次執行：十個工具仍然全部 not found，但 M12 那條檢查必須真的跑起 nvim、
# tree-sitter 與 gcc 才會過 —— 它 PASS 了，所以工具都在、都能跑。也就是 PATH 重建
# 這段沒有生效，而**探針對此完全沉默**：detail 只有 'not found'，沒有說它搜了什麼，
# 也沒有說重建有沒有成功。沉默正是上一輪讓這件事讀不懂的原因。
assert_contains "PATH 重建的結果要記進 results，不能只留在主控台" "$_probe" 'ProbePathReport'
assert_contains "PATH 重建本身是一條可以 FAIL 的檢查（靜靜失敗就是這次的問題）" \
    "$_probe" "Check 'PATH rebuilt from Machine+User environment'"
# v5 第 2 項要求「記下實際找到的路徑」，是綁在那組 tool on PATH 檢查上的；v6 把整組
# 移除之後這條義務隨之消失。取而代之的是套件檢查失敗時要帶 winget 的輸出尾段。
assert_contains "套件檢查失敗時要帶 winget 的輸出尾段" "$_probe" 'winget list -> $LASTEXITCODE'

# 十條 tool on PATH 檢查已移除 —— 修了三輪都沒修好、根因未找到，而一條
# 已知會紅的檢查會讓人學會忽略 FAIL。整段子程序查找機制一併移除。
assert_not_contains "子程序查找機制已移除" "$_probe" 'Invoke-ToolLookup'
# 針對「那組 Check 不存在」，不是「這個詞不准出現」——註解裡解釋為什麼移除是合理的，
# 而且比默默刪掉有用。
assert_not_contains "tool on PATH 那組檢查已移除" "$_probe" 'Check "tool on PATH'

# 換上來的是「套件裝了沒」：用產品腳本自己的判斷指令，不依賴 PATH。
assert_contains "改用 winget list --exact --id 確認套件已安裝" "$_probe" 'winget list --exact --id'
assert_contains "套件檢查的名稱進得了 results" "$_probe" 'winget package installed:'

# 這一條才是真的 oracle：探針的清單必須**等於**產品腳本的清單。寫死兩份清單的話，
# 產品加了一個套件而探針沒加，L9 就會悄悄少驗一個 —— 而 L9 是唯一能驗它的地方。
_probe_ids=$(sed -n "/\$wingetPackages = @(/,/^)/p" "$REPO/tests/sandbox/_probe.ps1" \
    | sed -n "s/^ *'\([^']*\)'.*/\1/p" | LC_ALL=C sort)
_script_ids=$(render_file windows .chezmoiscripts/run_onchange_before_30-install-winget-packages.ps1.tmpl \
    | sed -n "/^\$packages = @(/,/^)/p" | sed -n "s/^ *'\([^']*\)'.*/\1/p" | LC_ALL=C sort)
assert_not_blank "探針讀得到 winget 套件清單" "$_probe_ids"
assert_eq "探針的套件清單與 30-install-winget-packages 完全相同" "$_script_ids" "$_probe_ids"
# 固定目錄清單就是上一輪誤報的機制本身。唯一保留的例外是 mise 的 shim 目錄，
# 它不在 registry PATH 上（是 profile 的 mise activate 加的），必須單獨補、單獨說明。
_probe_fixed=$(grep -c "Join-Path \$env:ProgramFiles" "$REPO/tests/sandbox/_probe.ps1" || true)
assert_eq "探針不再靠寫死的 ProgramFiles 目錄清單判定 PATH" "0" "$_probe_fixed"
# 上面那 22 條是 assert_contains —— 子字串在不在，跟那一行會不會執行是兩回事。
# 獨立驗證用四個變異證明了差別：把 Git 的自舉整行**註解掉**、把三行搬到 chezmoi
# 呼叫**之後**、在正確的那行**之後再賦值一次**別的帳號、把 M12 檢查的**內容**換掉 ——
# 四個都存活整套 458 個測試（其中兩個連 supply-chain 都過，因為它的正則會匹配到
# 註解裡的內容）。子字串斷言只抓得到「刪除」，抓不到「停用、改序、覆寫」。
#
# 這兩個檔案不是模板，git 本來就追得到；但把關靠的是測試，不是靠人看 diff。
# 逐位元組比對是「golden pin」原本的意思。
for _pair in "init.ps1|$REPO/init.ps1" "_probe.ps1|$REPO/tests/sandbox/_probe.ps1" \
             "_probe.sh|$REPO/tests/sandbox/_probe.sh"; do
    _name=${_pair%%|*}; _path=${_pair##*|}
    assert_bytes_eq "verbatim golden：$_name 沒有被改動（含註解掉、改序、覆寫）" \
        "$GOLDEN/verbatim/$_name" "$_path"
done

# ---------- Linux 探針（_probe.sh）：Windows 探針的義務，加上「第二次之後」 ----------
# 這個 repo 真正出過的錯都在第二次執行才出現（chezmoi update 撞 /run/user/<uid>、
# 刪掉的 neovim 不會裝回），所以 Linux 探針不在第一次安裝後停下。少掉任何一段，
# 就是一份看起來通過、實際上沒問那個問題的結果。
_probe_sh=$(cat "$REPO/tests/sandbox/_probe.sh")
assert_contains "Linux 探針收 --branch（遠端模式）" "$_probe_sh" '--branch) [ $# -ge 2 ]'
assert_contains "遠端模式跑的是 GitHub 上那個分支的 init.sh（使用者的第一次安裝路徑）" \
    "$_probe_sh" 'gn00678465/dotfiles/$branch/init.sh'
assert_contains "遠端模式改從 chezmoi source-path 取來源樹" "$_probe_sh" 'chezmoi source-path'
assert_contains "沒有掛 /out 時輸出改寫到 \$HOME/chezmoi-probe" "$_probe_sh" '$HOME/chezmoi-probe'
assert_contains "結尾把 results.tsv 全文印到主控台" "$_probe_sh" 'results.tsv (full)'
assert_contains "結尾要印出 treesitter.log" "$_probe_sh" 'treesitter.log (tail'
assert_contains "子程序輸出邊收邊印" "$_probe_sh" 'run_streamed'
assert_contains "長步驟開始前先報預期多久" "$_probe_sh" 'probe: this usually takes'
assert_contains "Linux 探針會問 M12（treesitter parser 編不編得出來）" "$_probe_sh" "'nvim-treesitter builds a parser'"
assert_contains "Linux 探針釘 tree-sitter CLI 是 brew 的、而且跑得起來（Debian 12 的 glibc 回歸）" \
    "$_probe_sh" "tree-sitter CLI is brew's and runs on this glibc"
assert_contains "Linux 探針釘 nvim 是 versions.toml 的 pin" "$_probe_sh" 'NVIM v$pin'
assert_contains "Linux 探針會檢查 Windows 專屬檔案沒有落地" "$_probe_sh" 'Windows-only files did NOT land'
assert_contains "Linux 探針會檢查 symlink" "$_probe_sh" 'claude skills symlinks'
assert_contains "第二次 apply 必須不互動（--no-tty）" "$_probe_sh" 'chezmoi apply --no-tty'
assert_contains "第二次 apply 不得重新 bootstrap nvim" "$_probe_sh" 'second apply did not re-bootstrap nvim'
assert_contains "走一次 chezmoi git（chezmoi update 的 code path）" "$_probe_sh" 'chezmoi git -- status'
assert_contains "有 systemd 時檢查 linger 與 /run/user/<uid>" "$_probe_sh" 'loginctl show-user'
assert_contains "沒有 systemd 時那幾條是 SKIP，不是 PASS" "$_probe_sh" "skip '05-wsl-user-runtime-dir enabled linger"
assert_contains "刪掉 neovim 再 apply 要裝回來（50-neovim 是 run_）" \
    "$_probe_sh" "a removed neovim is reinstalled by the next apply"

# 兩份套件清單必須**等於**產品腳本的清單，理由與 winget 那條相同：產品加了套件而
# 探針沒加，L9 就悄悄少驗一個。
_probe_apt=$(sed -n "s/^apt_packages='\(.*\)'$/\1/p" "$REPO/tests/sandbox/_probe.sh" | tr ' ' '\n' | LC_ALL=C sort)
_script_apt=$(render_file linux .chezmoiscripts/run_onchange_before_10-install-packages.sh.tmpl \
    | sed -n 's/^for pkg in \(.*\); do$/\1/p' | tr ' ' '\n' | LC_ALL=C sort)
assert_not_blank "Linux 探針讀得到 apt 套件清單" "$_probe_apt"
assert_eq "Linux 探針的 apt 清單與 10-install-packages 完全相同" "$_script_apt" "$_probe_apt"
_probe_brew=$(sed -n "s/^brew_formulas='\(.*\)'$/\1/p" "$REPO/tests/sandbox/_probe.sh" | tr ' ' '\n' | LC_ALL=C sort)
_script_brew=$(render_file linux .chezmoiscripts/run_onchange_before_30-install-brew-packages.sh.tmpl \
    | sed -n 's/^for formula in \(.*\); do$/\1/p' | tr ' ' '\n' | LC_ALL=C sort)
assert_not_blank "Linux 探針讀得到 brew 清單" "$_probe_brew"
assert_eq "Linux 探針的 brew 清單與 30-install-brew-packages 完全相同" "$_script_brew" "$_probe_brew"

# Arch：探針的兩份 pacman 清單也要等於腳本的清單。
_probe_pac=$(sed -n "s/^pacman_packages='\(.*\)'$/\1/p" "$REPO/tests/sandbox/_probe.sh" | tr ' ' '\n' | LC_ALL=C sort)
_script_pac=$(render_file arch .chezmoiscripts/run_onchange_before_10-install-packages.sh.tmpl \
    | sed -n 's/^for pkg in \(.*\); do$/\1/p' | tr ' ' '\n' | LC_ALL=C sort)
assert_not_blank "Linux 探針讀得到 pacman 前置套件清單" "$_probe_pac"
assert_eq "Linux 探針的 pacman 前置清單與 10-install-packages（arch）完全相同" "$_script_pac" "$_probe_pac"
_probe_pac_tools=$(sed -n "s/^pacman_tools='\(.*\)'$/\1/p" "$REPO/tests/sandbox/_probe.sh" | tr ' ' '\n' | LC_ALL=C sort)
_script_pac_tools=$(render_file arch .chezmoiscripts/run_onchange_before_30-install-pacman-packages.sh.tmpl \
    | sed -n 's/^for pkg in \(.*\); do$/\1/p' | tr ' ' '\n' | LC_ALL=C sort)
assert_not_blank "Linux 探針讀得到 pacman 工具清單" "$_probe_pac_tools"
assert_eq "Linux 探針的 pacman 工具清單與 30-install-pacman-packages 完全相同" "$_script_pac_tools" "$_probe_pac_tools"
# S19 的 omarchy 專屬義務：這幾條少一條，L9 就答不了對應的 M2/M3/M4/M6 問題。
assert_contains "探針在 Arch 上檢查 ~/.config/nvim 沒有被搬進 .bak（M2）" "$_probe_sh" 'omarchy nvim config was left in place'
assert_contains "探針在 Arch 上檢查沒有 /home/linuxbrew（M3）" "$_probe_sh" 'no Homebrew on Arch'
assert_contains "探針在 Arch 上用真實 chezmoi 驗證 osRelease 接縫（M4）" "$_probe_sh" 'osRelease.id'
assert_contains "探針在 Arch 上檢查登入 zsh 有 OMARCHY_PATH（M6）" "$_probe_sh" 'OMARCHY_PATH'
assert_contains "探針在 Arch 上不移除 pacman 的 neovim" "$_probe_sh" "skip 'a removed neovim is reinstalled by the next apply'"
# arch-family-support S10/S11：探針要能在正式 omarchy（ID=omarchy）與純 Arch 上跑。
# 家族判斷看 ID_LIKE；omarchy 專屬檢查只在 omarchy 上跑，訊號與 50-neovim 同一個
# （pacman -Q omarchy-nvim，M6），純 Arch 改問 starter marker。
assert_contains "探針以 ID_LIKE 認出 Arch 家族（正式 omarchy 的 ID=omarchy）" "$_probe_sh" 'ID_LIKE'
assert_contains "探針以 pacman -Q omarchy-nvim 分辨 omarchy 與純 Arch（與 50-neovim 同一個訊號，M6）" "$_probe_sh" 'pacman -Q omarchy-nvim'
assert_contains "探針在純 Arch 上改問 starter marker" "$_probe_sh" 'nvim config is the LazyVim starter with our marker'
assert_contains "探針的 M4 接縫檢查接受 distro=omarchy" "$_probe_sh" 'omarchy|pacman|'
unset _probe_sh _probe_apt _script_apt _probe_brew _script_brew _probe_pac _script_pac _probe_pac_tools _script_pac_tools

# 測試層自己也會被刪掉：tests/run.sh 在指定的層檔案不存在時是 exit 0（`1..0`），
# 所以少了一層不會讓任何東西變紅。L8 是唯一驗證「接縫與真實 Windows 行為一致」
# 的層，每一條 Windows 與 macOS 的主張都經由那個接縫推導出來。
assert_eq "測試層的檔案集合" \
    "$(printf '%s\n' L1-platform.sh L11-render-golden.sh \
        L2-script-render-matrix.sh L3-managed-set.sh L4-syntax.sh L5-externals.sh \
        L6-file-golden.sh L7-behavior.sh L8-windows-seam.sh | LC_ALL=C sort)" \
    "$(ls "$REPO/tests/cases" | LC_ALL=C sort)"

unset _init _probe _probe_unguarded _probe_fixed _probe_ids _script_ids _pair _id _cmd _t _name _path
