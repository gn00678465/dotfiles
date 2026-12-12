# L3 — 每個平台上 chezmoi 到底會管哪些 target（不含 external，external 是 L5）。
#
# 這一層擋的是：.chezmoiignore 寫反 → Windows 上落下 .zshrc、
# 或 POSIX 上落下 AppData\。整份清單用 golden 比對，順便擋住「新增檔案卻忘了
# 給它平台守衛」以及「repo-only 的檔案漏掉、被裝進 $HOME」。

# LC_ALL=C：排序結果不能隨機器語系而變，否則 golden 在別台機器上會假失敗。
_managed() { cm "$1" managed --exclude=externals | LC_ALL=C sort; }

for _os in $POSIX_OSES; do
    assert_eq "$_os 的 managed 清單" "$(cat "$GOLDEN/managed-posix.txt")" "$(_managed "$_os")"
done
for _os in $WINDOWS_OSES; do
    assert_eq "$_os 的 managed 清單" "$(cat "$GOLDEN/managed-windows.txt")" "$(_managed "$_os")"
done
# 不加入 SSH mesh 的機器只少了 mesh 啟動器；Windows 本來就不部署它（用 profile 裡的函式）。
assert_eq "linux-nomesh 的 managed 清單只少了 mesh 啟動器" \
    "$(grep -vx '.local/bin/mesh' "$GOLDEN/managed-posix.txt")" "$(_managed linux-nomesh)"
assert_eq "windows-nomesh 的 managed 清單與加入的機器相同" \
    "$(cat "$GOLDEN/managed-windows.txt")" "$(_managed windows-nomesh)"

# 上面的 golden 一旦被誰「順手更新」就會失去意義，所以把最關鍵的幾條互斥性
# 再獨立寫一次。這幾條是使用者真的會看到的後果。
_win=$(_managed windows)
_lin=$(_managed linux)

for _t in .zshrc .zprofile .p10k.zsh .config/nvim/lua/plugins/completion.lua .config/uv/uv.toml; do
    assert_not_contains "windows 上不得管理 $_t" "$_win" "$_t"
done
for _t in .config/powershell/profile.ps1 AppData/Local/nvim/lua/plugins/completion.lua AppData/Roaming/uv/uv.toml; do
    assert_contains "windows 上必須管理 $_t" "$_win" "$_t"
done
for _t in AppData .config/powershell; do
    assert_not_contains "linux 上不得管理 $_t" "$_lin" "$_t"
done
for _t in .zshrc .p10k.zsh .config/nvim/lua/plugins/completion.lua .config/uv/uv.toml; do
    assert_contains "linux 上必須管理 $_t" "$_lin" "$_t"
done

# repo-only 的東西不可以落進 $HOME。docs/ 早就在 .chezmoiignore 裡，tests/ 是這次新加的。
for _os in $ALL_OSES; do
    _m=$(_managed "$_os")
    assert_not_contains "$_os 不得把 tests/ 裝進 \$HOME" "$_m" "tests"
    assert_not_contains "$_os 不得把 docs/ 裝進 \$HOME" "$_m" "docs"
    assert_not_contains "$_os 不得把 assets/ 裝進 \$HOME" "$_m" "assets"
done

# macOS 建立的 ~/.local 是 0700；來源若是 dot_local，apply 會把它放寬成 0755。
for _os in $POSIX_OSES; do
    assert_contains "$_os 的 ~/.local 目標權限是 0700" \
        "$(cm "$_os" dump --format json "$TMP/dest-$_os/.local")" '"perm": 448'
done

unset _os _t _win _lin _m

# ---------- .gitattributes：強制 LF checkout----------
# Git for Windows 預設 core.autocrlf=true，全新 Windows 會把來源樹 checkout 成 CRLF，
# 算繪結果就把 \r 帶進受管的設定檔（L9 第二次執行實際抓到）。這是 repo 端的性質，
# 不能靠使用者的 git 設定。
#
# 用 `git check-attr` 問 git 自己的判定，而不是比對 .gitattributes 的字串 ——
# 後者只證明檔案裡有那行字，不證明它對任何一個路徑真的生效。
for _f in dot_codex/modify_private_config.toml \
          dot_claude/modify_settings.json \
          dot_gemini/antigravity-cli/modify_settings.json \
          .chezmoiscripts/run_before_50-neovim.ps1.tmpl \
          .chezmoiscripts/run_onchange_before_30-install-pacman-packages.sh.tmpl \
          tests/sandbox/_probe.ps1 \
          init.ps1; do
    assert_eq "git 對 $_f 的 eol 判定是 lf" "lf" \
        "$(git -C "$REPO" check-attr eol -- "$_f" | sed 's/.*: //')"
done
unset _f

# ---------- 公開 repo 不得帶出明文機密 ----------
# 掃的是 `git add -A` 會收進去的全部檔案（已追蹤 + 未被忽略的新檔），不只受管目標：
# 私鑰外洩的路徑是「順手 commit」，不是 chezmoi。標記字串拆開組合，這支檔案才不會命中自己。
_files=$(git -C "$REPO" ls-files -co --exclude-standard)
_secret=$(cd "$REPO" && printf '%s\n' "$_files" | tr '\n' '\0' | xargs -0 grep -lF -- "AGE-SECRET""-KEY-" 2>/dev/null || true)
assert_blank "repo 裡沒有明文的 age 私鑰（只能有 key.txt.age）" "$_secret"
# mesh 登記表只能以 age 密文進 repo。看內容不看檔名：檔名寫對、內容卻是明文，
# 才是真正會外洩的情況。
_plain=$(printf '%s\n' "$_files" | awk -F/ '$NF ~ /mesh.*\.json/' | while IFS= read -r _f; do
    [ "$(head -n 1 "$REPO/$_f")" = "-----BEGIN AGE ENCRYPTED FILE-----" ] || printf '%s\n' "$_f"
done)
assert_blank "mesh 登記表沒有以明文進 repo" "$_plain"
unset _files _secret _plain _f
