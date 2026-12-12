# L2 — 腳本渲染矩陣。
#
# 這一層存在的唯一理由是這兩個實測事實：
#   F2 渲染後為空的腳本會被 chezmoi 靜默跳過（Linux 與 Windows 兩端皆然）
#   F3 非空的 .sh 在 Windows 上會硬失敗並中斷整個 apply
#       （fork/exec: %1 is not a valid Win32 application）
# 也就是說「跨平台隔離」在這個 repo 裡只有一種手段：渲染成空。
# 這裡逐一釘住每支腳本在每個平台上該空還是該不空。

# 該非空的平台清單。沒列在這張表裡的腳本會被視為「未預期的新腳本」而失敗，
# 免得新增一支腳本卻忘了給它平台守衛。
_expect() {
    case $1 in
        # 只在 isWSL = true 時非空；平台矩陣的 fixture 全是 isWSL = false，所以這裡
        # 是空清單，WSL 那一種渲染在下面用 native-wsl fixture 單獨釘。
        # arch 與 omarchy：brew 相關的
        # 兩支（20、30-brew）在 Arch 家族上必須是空的 —— 不裝 Homebrew，neovim 與工具全由
        # pacman 來。50-neovim 在 Arch 家族上**非空**（arch-family-support S5、D2）：它在
        # 執行期以 pacman -Q omarchy-nvim 決定要不要 clone LazyVim starter，純 Arch 沒有
        # omarchy-nvim，渲染成空會讓 nvim 沒有設定（F9）。
        run_before_00-age-identity.sh.tmpl)                   echo 'linux linux-arm64 arch omarchy darwin-arm64 darwin-amd64' ;;
        run_before_00-age-identity.ps1.tmpl)                  echo 'windows windows-arm64' ;;
        run_onchange_before_05-wsl-user-runtime-dir.sh.tmpl)   echo '' ;;
        run_onchange_before_10-install-packages.sh.tmpl)      echo 'linux linux-arm64 arch omarchy' ;;
        run_once_before_20-install-homebrew.sh.tmpl)          echo 'linux linux-arm64 darwin-arm64 darwin-amd64' ;;
        run_onchange_before_30-install-brew-packages.sh.tmpl) echo 'linux linux-arm64 darwin-arm64 darwin-amd64' ;;
        run_onchange_before_30-install-pacman-packages.sh.tmpl) echo 'arch omarchy' ;;
        run_onchange_before_30-install-winget-packages.ps1.tmpl) echo 'windows windows-arm64' ;;
        run_onchange_before_35-install-ps-modules.ps1.tmpl)    echo 'windows windows-arm64' ;;
        run_onchange_after_40-git-lfs.sh.tmpl)                echo 'linux linux-arm64 arch omarchy darwin-arm64 darwin-amd64' ;;
        run_onchange_after_40-git-lfs.ps1.tmpl)               echo 'windows windows-arm64' ;;
        run_before_50-neovim.sh.tmpl)                echo 'linux linux-arm64 arch omarchy darwin-arm64 darwin-amd64' ;;
        run_before_50-neovim.ps1.tmpl)               echo 'windows windows-arm64' ;;
        run_after_55-cc-statusline.sh.tmpl)                   echo 'linux linux-arm64 arch omarchy darwin-arm64 darwin-amd64' ;;
        run_after_55-cc-statusline.ps1.tmpl)                  echo 'windows windows-arm64' ;;
        run_after_56-apm-go.sh.tmpl)                          echo 'linux linux-arm64 arch omarchy darwin-arm64 darwin-amd64' ;;
        run_after_56-apm-go.ps1.tmpl)                         echo 'windows windows-arm64' ;;
        run_after_57-gitleaks.sh.tmpl)                        echo 'linux linux-arm64 arch omarchy darwin-arm64 darwin-amd64' ;;
        run_after_57-gitleaks.ps1.tmpl)                       echo 'windows windows-arm64' ;;
        run_after_60-pwsh-profile.ps1.tmpl)                   echo 'windows windows-arm64' ;;
        # pacman 平台的 neovim 不走 versions.toml 的 pin，沒有東西可以比。
        run_after_90-neovim-update-check.sh.tmpl)             echo 'linux linux-arm64 darwin-arm64 darwin-amd64' ;;
        run_after_90-neovim-update-check.ps1.tmpl)            echo 'windows windows-arm64' ;;
        run_after_default-shell.sh.tmpl)                      echo 'linux linux-arm64 arch omarchy' ;;
        *) echo '__UNKNOWN__' ;;
    esac
}

# 表裡列到、但 source 樹裡不存在的腳本 —— 抓「整支檔案漏掉」
for _s in run_before_00-age-identity.sh.tmpl \
          run_before_00-age-identity.ps1.tmpl \
          run_onchange_before_05-wsl-user-runtime-dir.sh.tmpl \
          run_onchange_before_10-install-packages.sh.tmpl \
          run_once_before_20-install-homebrew.sh.tmpl \
          run_onchange_before_30-install-brew-packages.sh.tmpl \
          run_onchange_before_30-install-pacman-packages.sh.tmpl \
          run_onchange_before_30-install-winget-packages.ps1.tmpl \
          run_onchange_before_35-install-ps-modules.ps1.tmpl \
          run_onchange_after_40-git-lfs.sh.tmpl \
          run_onchange_after_40-git-lfs.ps1.tmpl \
          run_before_50-neovim.sh.tmpl \
          run_before_50-neovim.ps1.tmpl \
          run_after_55-cc-statusline.sh.tmpl \
          run_after_55-cc-statusline.ps1.tmpl \
          run_after_56-apm-go.sh.tmpl \
          run_after_56-apm-go.ps1.tmpl \
          run_after_57-gitleaks.sh.tmpl \
          run_after_57-gitleaks.ps1.tmpl \
          run_after_60-pwsh-profile.ps1.tmpl \
          run_after_90-neovim-update-check.sh.tmpl \
          run_after_90-neovim-update-check.ps1.tmpl \
          run_after_default-shell.sh.tmpl; do
    if [ -f "$REPO/.chezmoiscripts/$_s" ]; then
        _pass "腳本存在：$_s"
    else
        _fail "腳本存在：$_s" "$REPO/.chezmoiscripts/$_s 不存在"
    fi
done

for _f in "$REPO"/.chezmoiscripts/*; do
    _s=$(basename "$_f")
    _want=$(_expect "$_s")
    if [ "$_want" = '__UNKNOWN__' ]; then
        _fail "腳本 $_s 在平台表裡有登記" \
              "新增腳本必須同時在 tests/cases/L2 的 _expect 表裡宣告它該在哪些平台非空"
        continue
    fi
    for _os in $ALL_OSES; do
        _out=$(render_file "$_os" ".chezmoiscripts/$_s" 2>&1)
        case " $_want " in
            *" $_os "*) assert_not_blank "$_s 在 $_os 上非空" "$_out" ;;
            *)          assert_blank     "$_s 在 $_os 上渲染成空" "$_out" ;;
        esac
    done
done

# 結構性不變式，與上面那張表互相獨立：
#   Windows 上不得有任何非空的 .sh（F3：會中斷整個 apply）
#   POSIX  上不得有任何非空的 .ps1（POSIX 沒有 pwsh 也不該有）
# 就算有人改壞了上面的表，這兩條也會擋下來。
for _f in "$REPO"/.chezmoiscripts/*.sh.tmpl; do
    [ -e "$_f" ] || continue
    assert_blank "不變式：$(basename "$_f") 在 windows 上必須是空的" \
        "$(render_file windows ".chezmoiscripts/$(basename "$_f")" 2>&1)"
done
for _f in "$REPO"/.chezmoiscripts/*.ps1.tmpl; do
    [ -e "$_f" ] || continue
    for _os in $POSIX_OSES; do
        assert_blank "不變式：$(basename "$_f") 在 $_os 上必須是空的" \
            "$(render_file "$_os" ".chezmoiscripts/$(basename "$_f")" 2>&1)"
    done
done

unset _s _f _want _out _os

# 05-wsl-user-runtime-dir 的守衛是 isWSL，不是 OS：WSL 會把 XDG_RUNTIME_DIR 塞進
# 每一個 process 卻不建那個目錄，原生 Linux 的 logind 會在登入時自己建。所以它在
# isWSL = true 時必須非空，在同一個 OS 的 isWSL = false 時必須是空的。
_wsl=$(render_file native-wsl .chezmoiscripts/run_onchange_before_05-wsl-user-runtime-dir.sh.tmpl 2>&1)
assert_not_blank "05-wsl-user-runtime-dir 在 isWSL = true 時非空" "$_wsl"
assert_contains "05-wsl-user-runtime-dir 用 loginctl enable-linger（不是 mkdir，那個目錄歸 logind 管）" \
    "$_wsl" 'loginctl enable-linger'
assert_blank "05-wsl-user-runtime-dir 在原生 Linux（isWSL = false）渲染成空" \
    "$(render_file native .chezmoiscripts/run_onchange_before_05-wsl-user-runtime-dir.sh.tmpl 2>&1)"
unset _wsl

# 跨檔案一致性：POSIX 與 Windows 的 50-neovim 是兩份檔案，但它們必須釘同一個
# neovim 版本、同一個 marker 檔名、同一個 starter repo。這三個值一旦各寫各的，
# 就會出現「有人 bump 了一邊，另一邊悄悄留在舊版」的分歧。
_posix_nvim=$(render_file linux .chezmoiscripts/run_before_50-neovim.sh.tmpl)
_win_nvim=$(render_file windows .chezmoiscripts/run_before_50-neovim.ps1.tmpl)

_pin_posix=$(printf '%s\n' "$_posix_nvim" | sed -n 's/.*neovim@\([0-9][0-9.]*\).*/\1/p' | head -1)
_pin_win=$(printf '%s\n' "$_win_nvim" | sed -n 's/.*neovim@\([0-9][0-9.]*\).*/\1/p' | head -1)
assert_not_blank "POSIX 50-neovim 有釘住的 neovim 版本" "$_pin_posix"
assert_eq "兩個平台的 50-neovim 釘同一個 neovim 版本" "$_pin_posix" "$_pin_win"

_marker_posix=$(printf '%s\n' "$_posix_nvim" | sed -n 's/.*\(\.chezmoi-[a-z-]*\).*/\1/p' | head -1)
_marker_win=$(printf '%s\n' "$_win_nvim" | sed -n 's/.*\(\.chezmoi-[a-z-]*\).*/\1/p' | head -1)
assert_not_blank "POSIX 50-neovim 有 marker 檔名" "$_marker_posix"
assert_eq "兩個平台的 50-neovim 用同一個 marker 檔名" "$_marker_posix" "$_marker_win"

_starter_posix=$(printf '%s\n' "$_posix_nvim" | sed -n 's|.*\(https://github.com/[^ "]*\).*|\1|p' | head -1)
_starter_win=$(printf '%s\n' "$_win_nvim" | sed -n 's|.*\(https://github.com/[^ "]*\).*|\1|p' | head -1)
assert_eq "兩個平台的 50-neovim clone 同一個 starter repo" "$_starter_posix" "$_starter_win"

unset _posix_nvim _win_nvim _pin_posix _pin_win _marker_posix _marker_win _starter_posix _starter_win

# 50-neovim 兩邊都是 run_（每次 apply 都跑），不是 run_onchange_：腳本冪等，而
# 「使用者刪掉 neovim → 下一次 apply 裝回來」只有 run_ 做得到。run_onchange_ 只在
# 自己的 hash 變時重跑，chezmoi 還把那個 hash 記在 scriptState 與 entryState 兩個
# bucket，重裝等於手動刪 state（實測）。
for _s in run_before_50-neovim.sh.tmpl run_before_50-neovim.ps1.tmpl; do
    if [ -f "$REPO/.chezmoiscripts/$_s" ]; then _pass "50-neovim 是 run_ 不是 run_onchange_：$_s"
    else _fail "50-neovim 是 run_ 不是 run_onchange_：$_s" "找不到 ${_s}（改回 run_onchange_ 會讓刪掉的 neovim 不再裝回）"; fi
done
unset _s

# 90-neovim-update-check：拿來比較的 pin 必須就是 50-neovim 裝的那一個，否則升級
# 之後通知還會繼續跳（或該跳的時候不跳）。通知器依平台不同，各自只能出現自己那一個。
_pin_nvim=$(sed -n 's/^neovim = "\(.*\)"$/\1/p' "$REPO/.chezmoitemplates/versions.toml")
_chk_linux=$(render_file linux .chezmoiscripts/run_after_90-neovim-update-check.sh.tmpl)
_chk_darwin=$(render_file darwin-arm64 .chezmoiscripts/run_after_90-neovim-update-check.sh.tmpl)
_chk_wsl=$(render_file native-wsl .chezmoiscripts/run_after_90-neovim-update-check.sh.tmpl)
_chk_win=$(render_file windows .chezmoiscripts/run_after_90-neovim-update-check.ps1.tmpl)
assert_not_blank "versions.toml 有 neovim 的 pin" "$_pin_nvim"
assert_contains "POSIX 90-neovim-update-check 比較的是 versions.toml 的 pin" "$_chk_linux" "pinned='$_pin_nvim'"
assert_contains "Windows 90-neovim-update-check 比較的是 versions.toml 的 pin" "$_chk_win" "\$pinned = '$_pin_nvim'"
assert_contains "linux 用 notify-send" "$_chk_linux" 'notify-send --app-name=chezmoi'
assert_not_contains "linux 沒有 osascript" "$_chk_linux" 'osascript'
assert_not_contains "linux 沒有 powershell.exe" "$_chk_linux" 'powershell.exe'
assert_contains "macOS 用 osascript" "$_chk_darwin" 'osascript -e "display notification'
assert_not_contains "macOS 沒有 notify-send" "$_chk_darwin" 'notify-send'
assert_contains "WSL 經 interop 交給 powershell.exe" "$_chk_wsl" 'powershell.exe -NoProfile -NonInteractive -EncodedCommand'
assert_not_contains "WSL 沒有 notify-send" "$_chk_wsl" 'notify-send'
assert_contains "Windows 交給 powershell.exe（5.1 才有 WinRT toast）" "$_chk_win" 'powershell.exe -NoProfile -NonInteractive -EncodedCommand'
# toast 的內容由 WSL 與 Windows 共用同一份 partial。
for _c in "$_chk_wsl" "$_chk_win"; do
    assert_contains "toast 走 windows-toast partial" "$_c" 'ToastNotificationManager]::CreateToastNotifier'
done
unset _pin_nvim _chk_linux _chk_darwin _chk_wsl _chk_win _c

# 55-cc-statusline：兩個平台必須從 versions.toml 取同一個版本，並且複製到
# modify_settings.json 寫進 statusLine.command 的路徑。
_cc_posix=$(render_file linux .chezmoiscripts/run_after_55-cc-statusline.sh.tmpl)
_cc_win=$(render_file windows .chezmoiscripts/run_after_55-cc-statusline.ps1.tmpl)
_cc_pin_posix=$(printf '%s\n' "$_cc_posix" | sed -n 's/.*StatusLine@\([0-9][0-9.]*\).*/\1/p' | head -1)
_cc_pin_win=$(printf '%s\n' "$_cc_win" | sed -n 's/.*StatusLine@\([0-9][0-9.]*\).*/\1/p' | head -1)
assert_not_blank "POSIX 55-cc-statusline 有釘住的版本" "$_cc_pin_posix"
assert_eq "兩個平台的 55-cc-statusline 釘同一個版本" "$_cc_pin_posix" "$_cc_pin_win"
assert_contains "POSIX 55-cc-statusline 複製到 ~/.claude/cc-statusline/cc-statusline" \
    "$_cc_posix" 'dest_dir="$HOME/.claude/cc-statusline"'
assert_contains "Windows 55-cc-statusline 複製到 ~/.claude/cc-statusline/cc-statusline.exe" \
    "$_cc_win" "\$destDir = Join-Path \$HOME '.claude\\cc-statusline'"
# run_ 而不是 run_onchange_：理由與 50-neovim 相同，刪掉的 binary 下一次 apply 會裝回來。
for _s in run_after_55-cc-statusline.sh.tmpl run_after_55-cc-statusline.ps1.tmpl; do
    if [ -f "$REPO/.chezmoiscripts/$_s" ]; then _pass "55-cc-statusline 是 run_ 不是 run_onchange_：$_s"
    else _fail "55-cc-statusline 是 run_ 不是 run_onchange_：$_s" "找不到 $_s"; fi
done
unset _s _cc_posix _cc_win _cc_pin_posix _cc_pin_win

# 56-apm-go：兩個平台必須以 versions.toml 的前綴、帶 prerelease 選項安裝，並把同一個
# backend 加進 minimum_release_age_excludes。
_apm_pin=$(sed -n 's/^apmGo = "\(.*\)"$/\1/p' "$REPO/.chezmoitemplates/versions.toml")
_apm_posix=$(render_file linux .chezmoiscripts/run_after_56-apm-go.sh.tmpl)
_apm_win=$(render_file windows .chezmoiscripts/run_after_56-apm-go.ps1.tmpl)
assert_not_blank "versions.toml 有 apmGo" "$_apm_pin"
assert_contains "POSIX 56-apm-go 以 prerelease 選項與 versions.toml 的前綴安裝" "$_apm_posix" \
    "mise use --global \"\${backend}[prerelease=true]@$_apm_pin\""
assert_contains "Windows 56-apm-go 以 prerelease 選項與 versions.toml 的前綴安裝" "$_apm_win" \
    "\$tool = \"\${backend}[prerelease=true]@$_apm_pin\""
assert_contains "POSIX 56-apm-go 的 backend 是 github:gn00678465/apm-go" "$_apm_posix" "backend='github:gn00678465/apm-go'"
assert_contains "Windows 56-apm-go 的 backend 是 github:gn00678465/apm-go" "$_apm_win" "\$backend = 'github:gn00678465/apm-go'"
for _c in "$_apm_posix" "$_apm_win"; do
    assert_contains "56-apm-go 用 settings add（附加，不覆寫既有清單）" "$_c" 'mise settings add minimum_release_age_excludes'
    assert_not_contains "56-apm-go 不用 settings set（會蓋掉既有清單）" "$_c" 'mise settings set'
done
unset _apm_pin _apm_posix _apm_win _c

# 57-gitleaks：兩個平台必須以 versions.toml 的版本、經 aqua backend 安裝同一個 tool。
_gl_pin=$(sed -n 's/^gitleaks = "\(.*\)"$/\1/p' "$REPO/.chezmoitemplates/versions.toml")
_gl_posix=$(render_file linux .chezmoiscripts/run_after_57-gitleaks.sh.tmpl)
_gl_win=$(render_file windows .chezmoiscripts/run_after_57-gitleaks.ps1.tmpl)
assert_not_blank "versions.toml 有 gitleaks" "$_gl_pin"
assert_contains "POSIX 57-gitleaks 以 versions.toml 的版本安裝" "$_gl_posix" \
    "mise use --global 'aqua:gitleaks/gitleaks@$_gl_pin'"
assert_contains "Windows 57-gitleaks 以 versions.toml 的版本安裝" "$_gl_win" \
    "\$tool = 'aqua:gitleaks/gitleaks@$_gl_pin'"
for _s in run_after_57-gitleaks.sh.tmpl run_after_57-gitleaks.ps1.tmpl; do
    if [ -f "$REPO/.chezmoiscripts/$_s" ]; then _pass "57-gitleaks 是 run_ 不是 run_onchange_：$_s"
    else _fail "57-gitleaks 是 run_ 不是 run_onchange_：$_s" "找不到 $_s"; fi
done
unset _s _gl_pin _gl_posix _gl_win

# 60-pwsh-profile 必須挑 CurrentUserAllHosts（profile.ps1）而不是
# CurrentUserCurrentHost（Microsoft.PowerShell_profile.ps1）：Windows Terminal、
# VS Code 的整合終端機、裸 pwsh.exe 是三個不同的 host，只有 AllHosts 三者都載入。
# 目標路徑的「選擇」不在被抽出去的 partial 裡，所以 L7 的冪等測試涵蓋不到它。
_pwsh_profile=$(render_file windows .chezmoiscripts/run_after_60-pwsh-profile.ps1.tmpl)
# 比對的是實際的賦值那一行，不是「檔案裡有沒有出現這個字」——腳本的註解本來就
# 會提到 CurrentUserCurrentHost（說明為什麼不用它）。
assert_contains "60-pwsh-profile 把 \$target 指向 \$PROFILE.CurrentUserAllHosts" \
    "$_pwsh_profile" '$target = $PROFILE.CurrentUserAllHosts'
unset _pwsh_profile

# 每一支需要外部工具的 Windows 腳本都必須先套 windows-path partial。少了它，
# chezmoi 跑腳本時的 PATH 看不到 winget 剛裝好的東西，50-neovim 會走
# 「mise not found, skipping neovim」那條路 —— 而那條路**以 exit 0 結束**，
# 整個 neovim/LazyVim 安裝就靜靜地沒發生。實測過那個分歧。
for _s in run_onchange_before_30-install-winget-packages.ps1.tmpl \
          run_onchange_after_40-git-lfs.ps1.tmpl \
          run_before_50-neovim.ps1.tmpl \
          run_after_55-cc-statusline.ps1.tmpl \
          run_after_56-apm-go.ps1.tmpl \
          run_after_57-gitleaks.ps1.tmpl \
          run_after_90-neovim-update-check.ps1.tmpl; do
    _c=$(render_file windows ".chezmoiscripts/$_s")
    assert_contains "$_s 有套用 windows-path partial" "$_c" 'Microsoft\WinGet\Links'
    assert_contains "$_s 的 PATH 補強有含 mise shims" "$_c" 'mise\shims'
done

# PowerShell profile 的內容原本完全沒有被釘住：把主題檔名改掉、或整段拿掉
# PSReadLine 設定，都能存活整套測試。主題檔名尤其危險——external 裝的檔名與
# profile 讀的檔名不一致時，profile 裡的 Test-Path 守衛會**靜靜地跳過**
# oh-my-posh 初始化，使用者只會看到一個沒有主題的提示字元，沒有任何錯誤。
_profile=$(render_file windows private_dot_config/powershell/profile.ps1.tmpl)
_theme=$(render_file windows .chezmoiexternal.toml.tmpl | sed -n 's|^\["\.config/oh-my-posh/\(.*\)"\]$|\1|p')
assert_not_blank "external 有裝一個 oh-my-posh 主題檔" "$_theme"
assert_contains "profile 讀的主題檔名與 external 裝的那一個一致" "$_profile" "$_theme"
assert_contains "profile 有初始化 oh-my-posh" "$_profile" 'oh-my-posh init pwsh'
assert_contains "profile 有開啟 PSReadLine 的歷史預測（對應 zsh-autosuggestions）" \
    "$_profile" 'PredictionSource History'
assert_contains "profile 只在輸出未重新導向時開預測（否則 ssh 遠端指令每次都印錯誤）" \
    "$_profile" 'if (-not [Console]::IsOutputRedirected) {'
assert_contains "profile 有載入 PSFzf 的 TabExpansion（對應 fzf-tab）" "$_profile" '-TabExpansion'
assert_contains "profile 有啟用 mise" "$_profile" 'mise activate pwsh'
unset _s _c _profile _theme

# tree-sitter CLI 在兩個平台都要裝，而且要的是 **CLI**：brew 的 `tree-sitter` formula
# 從 0.27 起只裝函式庫，CLI 拆到 `tree-sitter-cli`。少了 CLI，LazyVim 會退回 mason 的
# GitHub 預編譯二進位，那個要 glibc 2.39，Debian 12（2.36）上每一個 parser 都編不過（實測）。
# 只看 `for formula` 那一行：腳本的註解本來就會提到 tree-sitter-cli（說明為什麼不是
# tree-sitter），比對整個檔案會讓「清單裡拿掉、註解裡還在」的 mutant 存活。
_brew=$(render_file linux .chezmoiscripts/run_onchange_before_30-install-brew-packages.sh.tmpl \
        | grep '^for formula')
assert_contains "brew 清單裝的是 tree-sitter-cli（CLI）" "$_brew" ' tree-sitter-cli'
assert_not_contains "brew 清單沒有只裝函式庫的 tree-sitter formula" "$_brew" ' tree-sitter '
assert_contains "winget 清單裝的是 tree-sitter.tree-sitter-cli" \
    "$(render_file windows .chezmoiscripts/run_onchange_before_30-install-winget-packages.ps1.tmpl)" \
    "'tree-sitter.tree-sitter-cli'"

# ---------- Arch----------
# S7：10-install-packages 依 pkgManager 分支。Arch 上沒有 dpkg/apt，Debian 上沒有
# pacman；兩邊都只能出現自己的那一組。安裝只用 -S --needed --noconfirm（
# 不 -Sy、不 -Syu、不 -R）。
_ten_arch=$(render_file arch .chezmoiscripts/run_onchange_before_10-install-packages.sh.tmpl)
_ten_linux=$(render_file linux .chezmoiscripts/run_onchange_before_10-install-packages.sh.tmpl)
assert_contains "10-install-packages 在 arch 上用 pacman -S --needed --noconfirm" "$_ten_arch" 'pacman -S --needed --noconfirm'
assert_not_contains "10-install-packages 在 arch 上沒有 apt-get" "$_ten_arch" 'apt-get'
assert_not_contains "10-install-packages 在 arch 上沒有 dpkg-query" "$_ten_arch" 'dpkg-query'
assert_not_contains "10-install-packages 在 arch 上沒有 pacman -Sy（部分升級／全系統升級都不准）" "$_ten_arch" 'pacman -Sy'
assert_not_contains "10-install-packages 在 arch 上沒有 pacman -R（不移除套件）" "$_ten_arch" 'pacman -R'
assert_not_contains "10-install-packages 在 arch 上沒有 --overwrite" "$_ten_arch" '--overwrite'
# 失敗提示要涵蓋「從未同步」與空金鑰環兩種全新映像的情況，而不只是「過期」。
# 確切指令留在 README，訊息只給指路，所以這裡連 README 那句一起釘住。
assert_contains "10-install-packages 的失敗提示提到金鑰環" "$_ten_arch" 'pacman-key'
assert_contains "10-install-packages 的失敗提示指向 README" "$_ten_arch" "README, section 'Arch 家族'"
assert_not_contains "10-install-packages 在 linux 上沒有 pacman" "$_ten_linux" 'pacman'
# 前置套件清單只看 for pkg 那一行：base-devel 給 nvim-treesitter 的 C compiler，
# zsh 給 default-shell，git/curl 是 chezmoi 與 external 的前提。
_ten_arch_pkgs=$(printf '%s\n' "$_ten_arch" | sed -n 's/^for pkg in \(.*\); do$/\1/p' | head -1)
assert_eq "10-install-packages 在 arch 上的前置套件清單" 'zsh git curl base-devel' "$_ten_arch_pkgs"
unset _ten_arch _ten_linux _ten_arch_pkgs

# S8：pacman 工具清單 = brew 工具清單 + neovim（Arch 的 neovim 由 pacman 來，
# 不走 mise，D1）。兩份清單只看安裝行，理由同上面 tree-sitter-cli 那一段。
_brew_list=$(printf '%s\n' "$_brew" | sed -n 's/^for formula in \(.*\); do$/\1/p' | head -1)
_pac=$(render_file arch .chezmoiscripts/run_onchange_before_30-install-pacman-packages.sh.tmpl)
_pac_list=$(printf '%s\n' "$_pac" | sed -n 's/^for pkg in \(.*\); do$/\1/p' | head -1)
assert_not_blank "brew 清單可解析" "$_brew_list"
assert_eq "pacman 工具清單 = brew 工具清單 + neovim" "$_brew_list neovim" "$_pac_list"
assert_contains "pacman 清單裝的是 tree-sitter-cli（CLI）" "$_pac_list" 'tree-sitter-cli'
assert_contains "30-install-pacman-packages 用 -S --needed --noconfirm" "$_pac" 'pacman -S --needed --noconfirm'
assert_not_contains "30-install-pacman-packages 沒有 pacman -Sy" "$_pac" 'pacman -Sy'
assert_not_contains "30-install-pacman-packages 沒有 pacman -R" "$_pac" 'pacman -R'
assert_not_contains "30-install-pacman-packages 沒有 --overwrite" "$_pac" '--overwrite'
unset _brew _brew_list _pac _pac_list

# S9：Arch 家族上任何渲染結果都不得出現 brew。
for _os in arch omarchy; do
    for _f in "$REPO"/.chezmoiscripts/*.sh.tmpl; do
        _s=$(basename "$_f")
        _c=$(render_file "$_os" ".chezmoiscripts/$_s" 2>&1)
        assert_not_contains "$_os / $_s 沒有 linuxbrew" "$_c" 'linuxbrew'
        assert_not_contains "$_os / $_s 沒有 brew shellenv" "$_c" 'brew shellenv'
    done
    for _t in dot_zshrc.tmpl dot_zprofile.tmpl; do
        _c=$(render_file "$_os" "$_t" 2>&1)
        assert_not_contains "$_os / $_t 沒有 linuxbrew" "$_c" 'linuxbrew'
        assert_not_contains "$_os / $_t 沒有 brew shellenv" "$_c" 'brew shellenv'
    done
done
unset _os _f _s _t _c

# ---------- Arch 家族----------
# S4：omarchy 的每一支腳本渲染結果必須與 arch 逐位元組相同。ID_LIKE 只是讓
# platform.toml 走到同一個 pkgManager，之後不該有任何地方再分辨兩者。
for _f in "$REPO"/.chezmoiscripts/*.sh.tmpl; do
    _s=$(basename "$_f")
    render_file arch ".chezmoiscripts/$_s" > "$TMP/l2-arch-$_s" 2>&1
    render_file omarchy ".chezmoiscripts/$_s" > "$TMP/l2-omarchy-$_s" 2>&1
    assert_bytes_eq "omarchy / $_s 的渲染與 arch 逐位元組相同" "$TMP/l2-arch-$_s" "$TMP/l2-omarchy-$_s"
done
unset _f _s

# 模板原始碼裡不得有任何以 omarchy 分支的 template action。
# 上面「omarchy 與 arch 逐位元組相同」只證明輸出相同，證不了原始碼沒有一個剛好輸出相同的分支；
# 這裡直接看原始碼：所有 .chezmoiscripts 模板與 zsh 檔案的 `{{ ... }}` 內不得出現 omarchy。
for _f in "$REPO"/.chezmoiscripts/*.tmpl "$REPO"/dot_zshrc.tmpl "$REPO"/dot_zprofile.tmpl "$REPO"/.chezmoitemplates/platform.toml; do
    _s=$(basename "$_f")
    _hits=$(grep -n '{{[^}]*omarchy[^}]*}}' "$_f" || true)
    assert_eq "原始碼 $_s 的 template action 裡沒有 omarchy 分支" "" "$_hits"
done
unset _f _s _hits

# S5：50-neovim 在 Arch 家族上執行，但走的是另一條路：neovim 來自 pacman（
# 沒有 mise 釘版本），LazyVim starter 只在沒有 omarchy-nvim 時才 clone（D2）。
_nv_arch=$(render_file arch .chezmoiscripts/run_before_50-neovim.sh.tmpl)
assert_contains "50-neovim 在 arch 上以 pacman -Q omarchy-nvim 決定是否跳過" "$_nv_arch" 'pacman -Q omarchy-nvim'
assert_not_contains "50-neovim 在 arch 上沒有 mise" "$_nv_arch" 'mise'
assert_not_contains "50-neovim 在 arch 上沒有 neovim@ 釘版本" "$_nv_arch" 'neovim@'
assert_not_contains "50-neovim 在 arch 上沒有 brew" "$_nv_arch" 'brew'
assert_contains "50-neovim 在 arch 上仍會 clone LazyVim starter" "$_nv_arch" 'git clone --depth 1'
assert_contains "50-neovim 在 arch 上仍用同一個 marker" "$_nv_arch" '.chezmoi-lazyvim-starter'
# 反向：Debian 那一份不得帶 pacman，它的 omarchy 判斷是 Arch 家族專屬的。
assert_not_contains "50-neovim 在 linux 上沒有 pacman" "$(render_file linux .chezmoiscripts/run_before_50-neovim.sh.tmpl)" 'pacman'
unset _nv_arch

# S10：40-git-lfs 在兩個發行版上都要跑 `git lfs install --skip-repo`，差別只在
# Debian 要先把 brew 的 git-lfs 放上 PATH。
_lfs_arch=$(render_file arch .chezmoiscripts/run_onchange_after_40-git-lfs.sh.tmpl)
_lfs_linux=$(render_file linux .chezmoiscripts/run_onchange_after_40-git-lfs.sh.tmpl)
assert_contains "40-git-lfs 在 arch 上仍執行 git lfs install --skip-repo" "$_lfs_arch" 'git lfs install --skip-repo'
assert_contains "40-git-lfs 在 linux 上先載入 brew shellenv" "$_lfs_linux" 'brew shellenv'
unset _lfs_arch _lfs_linux

# default-shell 在 Arch 上要把 `command -v zsh` 的結果對回 /etc/shells 裡的條目。
# L9 在 omarchy 實跑抓到的：Arch 的 /usr/sbin 是 /usr/bin 的 symlink，而 PATH 讓
# `command -v zsh` 回 /usr/sbin/zsh，/etc/shells 只列 /usr/bin/zsh 與 /bin/zsh，於是
# 腳本判定「不在 /etc/shells」、印出把 /usr/sbin/zsh 加進去的錯誤建議，登入 shell
# 永遠不會改（D3 沒有達成）。這段只在 pacman 平台渲染，Debian 的輸出不變。
_ds_arch=$(render_file arch .chezmoiscripts/run_after_default-shell.sh.tmpl)
_ds_linux=$(render_file linux .chezmoiscripts/run_after_default-shell.sh.tmpl)
assert_contains "default-shell 在 arch 上用 readlink -f 把 zsh 對回 /etc/shells 的條目" "$_ds_arch" 'readlink -f'
assert_contains "default-shell 在 arch 上逐行讀 /etc/shells" "$_ds_arch" '< /etc/shells'
assert_not_contains "default-shell 在 linux 上沒有這段（渲染不變）" "$_ds_linux" 'readlink -f'
unset _ds_arch _ds_linux

# ---------- .chezmoi.toml.tmpl：直譯器設定 ----------
# L9 第一次真實執行的根因：chezmoi 把 .ps1 寫到 %TEMP% 再交給直譯器，而全新
# Windows 的預設 ExecutionPolicy 是 Restricted，pwsh 7 也受它管（本機實測），
# 於是**第一支腳本就拒載**，整個 apply 在任何檔案落地前中止。乾淨的 Windows 11
# 使用者會在同一點失敗，這不是 Sandbox 特有的。
#
# 修法是讓 chezmoi 用它自己的直譯器設定跑：那份設定由 .chezmoi.toml.tmpl 產生，
# 而且**在同一次 init --apply 裡就生效**（實測：自訂直譯器留下了記號）。
_cfg_win=$(render_config windows)
assert_contains "Windows 的設定有釘住 .ps1 的直譯器" "$_cfg_win" '[interpreters.ps1]'
assert_contains "直譯器是 pwsh（不是 Windows PowerShell 5.1）" "$_cfg_win" 'command = "pwsh"'
assert_contains "直譯器帶 -ExecutionPolicy Bypass（Restricted 下腳本一律拒載）" \
    "$_cfg_win" '"-ExecutionPolicy", "Bypass"'
# chezmoi 的預設 args 只有 -NoLogo -File，於是腳本會載入使用者的 pwsh profile ——
# 也就是這個 repo 自己裝的那一份（oh-my-posh、PSFzf、mise）。安裝腳本的行為不該
# 取決於使用者的 profile，POSIX 那邊也沒有這個問題（chezmoi 不走互動 shell）。
assert_contains "直譯器帶 -NoProfile" "$_cfg_win" '"-NoProfile"'
assert_contains "直譯器的最後一個參數是 -File（腳本路徑接在後面）" "$_cfg_win" '"-File"]'

# POSIX 端不得出現這段：那裡沒有 execution policy，多一個設定就是多一條分歧。
for _os in linux linux-arm64 darwin-arm64 darwin-amd64; do
    assert_not_contains "$_os 的設定沒有 interpreters 區段" \
        "$(render_config "$_os")" 'interpreters'
done
unset _cfg_win _os

# ---------- 不加入 SSH mesh 的機器 ----------
# age 私鑰目前只用來解開 mesh 登記表。config 帶 mesh = false 的機器不設定 age、不還原
# 私鑰，也不部署 mesh 工具；沒有這個 key 的 config（開關出現前就設定好的機器）照舊加入。
for _os in linux windows; do
    _cfg=$(render_config "$_os-nomesh")
    assert_contains "$_os 不加入時 config 記下 mesh = false" "$_cfg" 'mesh = false'
    assert_not_contains "$_os 不加入時不設定 age 加密" "$_cfg" 'encryption'
    assert_not_contains "$_os 不加入時沒有 [age] 區段" "$_cfg" '[age]'
    _cfg=$(render_config "$_os")
    assert_contains "$_os 沒有 mesh key 時視為加入" "$_cfg" 'mesh = true'
    assert_contains "$_os 加入時設定 age 加密" "$_cfg" 'encryption = "age"'
done
assert_blank "不加入的 POSIX 機器不還原 age 私鑰" \
    "$(render_file linux-nomesh .chezmoiscripts/run_before_00-age-identity.sh.tmpl)"
assert_blank "不加入的 Windows 機器不還原 age 私鑰" \
    "$(render_file windows-nomesh .chezmoiscripts/run_before_00-age-identity.ps1.tmpl)"
assert_not_contains "不加入的 Windows 機器的 profile 沒有 mesh 函式" \
    "$(render_file windows-nomesh private_dot_config/powershell/profile.ps1.tmpl)" 'function mesh'
assert_contains "加入的 Windows 機器的 profile 有 mesh 函式" \
    "$(render_file windows private_dot_config/powershell/profile.ps1.tmpl)" 'function mesh'
unset _cfg _os

# ---------- M12 的處置----------
# zig 進 winget 清單的唯一理由是「當 nvim-treesitter 的 C compiler」。實測推翻：
# nvim-treesitter main 回報 C compiler ❌，而 zig version 在同一個終端機是 0.16.0
# ——zig 裝好了也找得到，是它的需求檢查不認 zig。所以換成 WinLibs 的 gcc。
_winget=$(render_file windows .chezmoiscripts/run_onchange_before_30-install-winget-packages.ps1.tmpl)
assert_contains "winget 清單有 WinLibs 的 gcc（nvim-treesitter 認得的 C compiler）" \
    "$_winget" "'BrechtSanders.WinLibs.POSIX.UCRT'"
assert_not_contains "zig 已從 winget 清單移除（它的唯一理由已不成立）" "$_winget" "'zig.zig'"
unset _winget
