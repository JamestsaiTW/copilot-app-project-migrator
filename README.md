# GitHub Copilot App 專案掃描與還原

這組工具可以從 Windows 電腦上的 GitHub Copilot App 讀取已設定的專案，輸出 JSON 備份；之後可用備份重建 Git repository 的本機工作目錄。它不會備份或還原 Copilot 對話、App 的完整設定、專案資料夾內容或未提交的程式碼變更。

## 開始前：設定與對話備份（可選）

只搬移專案清單時，不需要複製整個 `.copilot` 資料夾。本工具也不會自動備份它；如果想另行保留可能存放在本機的設定與對話，可以手動備份：

1. 關閉 Copilot App、CLI 等可能存取 `.copilot` 的程序，以降低資料庫備份不一致的風險。
2. 按 `Win + R`，輸入 `%USERPROFILE%` 並按 Enter。在檔案總管中找到 `.copilot`；若看不到，請開啟「顯示隱藏項目」。
3. **複製** `.copilot` 資料夾，貼到空間足夠的安全位置，例如加密外接磁碟上的備份資料夾。不要剪下原始資料夾，也不要把備份放在 `.copilot` 裡面。

   或在 PowerShell 使用以下指令。先將 `$destination` 改成**尚不存在的完整路徑**，且不能在 `.copilot` 內，也不能透過連結指向其中：

   ```powershell
   $source = Join-Path $env:USERPROFILE '.copilot'
   $destination = 'E:\CopilotBackup\.copilot'

   if (-not (Test-Path -LiteralPath $source -PathType Container)) {
       throw "找不到來源：$source"
   }
   if (Test-Path -LiteralPath $destination) {
       throw "備份目的地已存在：$destination"
   }

   $sourcePath = [System.IO.Path]::GetFullPath($source).TrimEnd('\')
   $destinationPath = [System.IO.Path]::GetFullPath($destination).TrimEnd('\')
   if ($destinationPath.Equals($sourcePath, [StringComparison]::OrdinalIgnoreCase) -or
       $destinationPath.StartsWith($sourcePath + '\', [StringComparison]::OrdinalIgnoreCase)) {
       throw '備份目的地不能在 .copilot 內'
   }

   robocopy $sourcePath $destinationPath /E /XJ /R:2 /W:2
   $exitCode = $LASTEXITCODE
   if ($exitCode -ge 8) {
       throw "Robocopy 未完成，代碼：$exitCode。請查看上方輸出。"
   }
   if ($exitCode -ge 4) {
       Write-Warning "Robocopy 回傳 $exitCode，請檢查不一致的項目。"
   } else {
       Write-Host "複製結束：$destinationPath。請檢查上方輸出。"
   }
   ```

   此指令使用 `/XJ` 排除符號連結和接合點，以避免複製時循環。**這些連結及其指向的內容不會被備份**；如有需要，請另行檢查並備份。預設也不會保留所有權限與擁有者資訊。

4. 確認複製過程沒有報錯，並檢查備份資料夾的內容。如需壓縮，請對備份副本操作；壓縮工具可能忽略隱藏檔或連結，而一般 ZIP 不一定有加密。

此資料夾可能包含對話、專案程式碼、工作樹、快取及 MCP 憑證等敏感資料，也可能佔用大量空間。建議加密保存，不要提交至 GitHub 或公開分享。

這只是額外備份，**不保證涵蓋所有設定或對話，也不保證能在新電腦直接還原**。資料可能受本機路徑、App 版本及登入狀態影響；請先保留新電腦的既有資料，不要直接用備份覆蓋其 `.copilot` 資料夾。

## 檔案

- `CopilotProjects.ps1`：掃描與還原專案。
- `copilot-projects-<電腦名稱>.json`：執行掃描後產生的清單與 Git 狀態，不包含在儲存庫中。
- `README.md`：本說明文件。

## 在原電腦掃描

1. 將 `CopilotProjects.ps1` 複製到要保存備份的位置，或把它與其他備份檔放在同一資料夾。
2. 開啟 PowerShell，切換至該資料夾並執行：

```powershell
Set-Location 'D:\CopilotBackup'
.\CopilotProjects.ps1 -Scan
```

預設會在腳本所在資料夾產生 `copilot-projects-<電腦名稱>.json`。可用 `-OutDir` 指定輸出位置：

```powershell
.\CopilotProjects.ps1 -Scan -OutDir 'E:\CopilotBackup'
```

掃描需要能讀取 `$env:USERPROFILE\.copilot\data.db`，並使用 Windows 內建的 `winsqlite3.dll`。若資料庫不在預設位置，可指定 `-DbPath`。若 repo 目錄存在且安裝了 Git，掃描也會記錄 origin URL、目前分支、是否有未提交變更及未推送提交數；`Unpushed = -1` 代表無法計算（例如沒有 upstream），並非已確認沒有未推送提交。

## 移到新電腦與預覽還原

把 `CopilotProjects.ps1` 和掃描產生的 JSON 檔複製到新電腦。新電腦需要 Windows、Git，以及可存取相關 GitHub repository 的登入權限。先預覽將採取的動作，不會真的 clone：

```powershell
Set-Location 'D:\CopilotBackup'
.\CopilotProjects.ps1 -Restore -File '.\copilot-projects-OLDPC.json' -WhatIf
```

如果新電腦的使用者資料夾或磁碟路徑不同，可指定路徑前綴替換，例如：

```powershell
.\CopilotProjects.ps1 -Restore `
  -File '.\copilot-projects-OLDPC.json' `
  -ReplaceFrom 'C:\Users\OldName' `
  -ReplaceTo 'C:\Users\NewName' `
  -WhatIf
```

確認預覽的目的路徑正確後，拿掉 `-WhatIf` 執行正式還原：

```powershell
.\CopilotProjects.ps1 -Restore `
  -File '.\copilot-projects-OLDPC.json' `
  -ReplaceFrom 'C:\Users\OldName' `
  -ReplaceTo 'C:\Users\NewName'
```

路徑相同時，省略 `-ReplaceFrom` 和 `-ReplaceTo`。可用 `gh auth login` 登入 GitHub；若有私有 repo，帳號需有該 repo 的存取權。公開 repo 通常可直接 clone。

## 還原後

- Git repository 專案會 clone 到備份記錄的路徑；若目錄已存在，腳本會跳過。腳本不會顯示切換分支的錯誤，結束時的「完成」訊息也不保證 clone 或切換分支成功。請檢查 Git 輸出，並手動確認目錄和分支。
- Folder 類專案只會列出需要手動複製的路徑，工具不會搬移其內容。請自行從備份或原電腦複製這些資料夾。
- 這個工具不會自動把路徑登錄回 Copilot App。還原完成後，在 App 中使用 **Add repository / folder** 重新加入各路徑。
- 先前掃描標示有未提交或未推送變更的 repo，不會因 clone 自動帶回那些變更。請在原電腦先 commit/push，或另外備份工作目錄及變更。

## 安全與保留

JSON 備份包含電腦名稱、Windows 使用者名稱、本機路徑及 Git 遠端 URL。請當作個人資料保管，不要提交至 GitHub 或公開分享；遠端 URL 若含存取憑證，更應視為機密。此備份不是完整磁碟或 Copilot 設定備份，登入憑證也不會搬移。

