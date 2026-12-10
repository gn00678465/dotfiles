#Requires -Version 7
# 還原解密 encrypted_ 檔案用的 age 私鑰。repo 裡只有 key.txt.age：私鑰以密碼
# （scrypt）加密，密碼存在 Vaultwarden。POSIX 版是 00-age-identity.sh.tmpl，兩邊逐條對稱。
# `run_before_`：沒有終端機而跳過的那一次，下一次 apply 會再試；它也排在
# 30-install-winget-packages 之前，所以只用 chezmoi 自己的 `age decrypt`。
$ErrorActionPreference = 'Stop'

$src = Join-Path $env:CHEZMOI_SOURCE_DIR 'key.txt.age'
# 與 chezmoi 展開 [age] identity 的 `~` 用同一個家目錄。
$id = Join-Path $env:CHEZMOI_HOME_DIR '.config/chezmoi/key.txt'

if (-not (Test-Path $src)) { exit 0 }
if ((Test-Path $id) -and (Get-Item $id).Length -gt 0) { exit 0 }

# 輸入密碼需要主控台；`apply --no-tty`、經 ssh 轉送的 agent 都沒有。跳過（exit 0）
# 讓 apply 其餘部分照跑；加密檔隨後會以 age 自己的 no identity 錯誤失敗，訊息就指向原因。
if ([Console]::IsInputRedirected) {
    Write-Warning "chezmoi: age identity missing; run 'chezmoi apply' in a terminal to restore it"
    exit 0
}

New-Item -ItemType Directory -Force (Split-Path $id) | Out-Null
$tmp = "$id.tmp.$PID"
try {
    Write-Host 'chezmoi: restoring the age identity from key.txt.age'
    # 自己顯示標籤來讀密碼：chezmoi 的全螢幕密碼提示在 Windows 的腳本裡畫不出來。
    # 密碼經管線交給 `--no-tty`（它從 stdin 讀一行），不經過命令列參數。
    for ($n = 1; ; $n++) {
        $secure = Read-Host -AsSecureString -Prompt 'age passphrase (Vaultwarden: dotfiles age identity)'
        $pw = [Net.NetworkCredential]::new('', $secure).Password
        $pw | & $env:CHEZMOI_EXECUTABLE --no-tty age decrypt --passphrase --output $tmp $src | Out-Null
        $ok = $LASTEXITCODE -eq 0
        $pw = $null
        if ($ok) { break }
        if ($n -ge 3) { throw 'chezmoi: age identity not restored after 3 attempts' }
    }
    # 家目錄繼承下來的 ACL 可能多給別的群組讀取權；私鑰只留給目前使用者。
    icacls $tmp /inheritance:r /grant:r "${env:USERNAME}:F" | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "icacls failed ($LASTEXITCODE)" }
    Move-Item -Force $tmp $id
    Write-Host "chezmoi: age identity restored to $id"
} finally {
    Remove-Item $tmp -ErrorAction SilentlyContinue
}
