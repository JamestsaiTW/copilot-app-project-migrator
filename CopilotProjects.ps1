<#
.SYNOPSIS
  掃描 / 還原 GitHub Copilot App 的專案清單。不需要 Python，使用 Windows 內建 winsqlite3.dll。

.EXAMPLE
  # 1) 在舊電腦掃描（輸出 copilot-projects-<電腦名稱>.json）
  .\CopilotProjects.ps1 -Scan

  # 2) 在新電腦還原（clone repo、檢查資料夾）
  .\CopilotProjects.ps1 -Restore -File .\copilot-projects-PC01.json

  # 新電腦使用者名稱不同時，替換路徑前綴
  .\CopilotProjects.ps1 -Restore -File .\copilot-projects-PC01.json -ReplaceFrom 'C:\Users\OldName' -ReplaceTo 'C:\Users\NewName'

  # 先預覽，不實際動作
  .\CopilotProjects.ps1 -Restore -File .\xxx.json -WhatIf
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [switch]$Scan,
    [switch]$Restore,
    [string]$File,
    [string]$OutDir = $PSScriptRoot,
    [string]$DbPath = "$env:USERPROFILE\.copilot\data.db",
    [string]$ReplaceFrom,
    [string]$ReplaceTo
)
$ErrorActionPreference = 'Continue'

function Read-CopilotProjects([string]$db) {
    if (-not ('WinSqlite' -as [type])) {
        Add-Type -TypeDefinition @'
using System; using System.Text; using System.Collections.Generic; using System.Runtime.InteropServices;
public static class WinSqlite {
  [DllImport("winsqlite3.dll")] static extern int sqlite3_open_v2(byte[] f, out IntPtr db, int flags, IntPtr vfs);
  [DllImport("winsqlite3.dll")] static extern int sqlite3_prepare16_v2(IntPtr db, [MarshalAs(UnmanagedType.LPWStr)] string sql, int n, out IntPtr st, IntPtr tail);
  [DllImport("winsqlite3.dll")] static extern int sqlite3_step(IntPtr st);
  [DllImport("winsqlite3.dll")] static extern int sqlite3_column_count(IntPtr st);
  [DllImport("winsqlite3.dll")] static extern IntPtr sqlite3_column_name16(IntPtr st, int i);
  [DllImport("winsqlite3.dll")] static extern IntPtr sqlite3_column_text16(IntPtr st, int i);
  [DllImport("winsqlite3.dll")] static extern int sqlite3_finalize(IntPtr st);
  [DllImport("winsqlite3.dll")] static extern int sqlite3_close(IntPtr db);
  [DllImport("winsqlite3.dll")] static extern IntPtr sqlite3_errmsg16(IntPtr db);
  public static List<Dictionary<string,string>> Query(string path, string sql) {
    IntPtr db; var rows = new List<Dictionary<string,string>>();
    var p = Encoding.UTF8.GetBytes(path + "\0");
    if (sqlite3_open_v2(p, out db, 1 /*READONLY*/, IntPtr.Zero) != 0) throw new Exception("open failed: " + Marshal.PtrToStringUni(sqlite3_errmsg16(db)));
    try {
      IntPtr st;
      if (sqlite3_prepare16_v2(db, sql, -1, out st, IntPtr.Zero) != 0) throw new Exception(Marshal.PtrToStringUni(sqlite3_errmsg16(db)));
      int n = sqlite3_column_count(st);
      while (sqlite3_step(st) == 100) {
        var r = new Dictionary<string,string>();
        for (int i = 0; i < n; i++) r[Marshal.PtrToStringUni(sqlite3_column_name16(st, i))] = Marshal.PtrToStringUni(sqlite3_column_text16(st, i));
        rows.Add(r);
      }
      sqlite3_finalize(st);
    } finally { sqlite3_close(db); }
    return rows;
  }
}
'@
    }
    $sql = "SELECT name, container_kind, main_repo_path, default_branch, github_owner, github_repo FROM projects ORDER BY created_at"
    [WinSqlite]::Query($db, $sql)
}

if ($Scan) {
    if (-not (Test-Path -LiteralPath $DbPath)) { throw "找不到 $DbPath" }
    $items = foreach ($r in Read-CopilotProjects $DbPath) {
        $path = $r['main_repo_path']
        $o = [ordered]@{
            Name = $r['name']; Kind = $r['container_kind']; Path = $path
            GitHubRepo = if ($r['github_repo']) { "$($r['github_owner'])/$($r['github_repo'])" } else { '' }
            DefaultBranch = $r['default_branch']
            Exists = (Test-Path -LiteralPath $path)
            RemoteUrl = ''; Branch = ''; Dirty = $false; Unpushed = 0
        }
        if ($o.Exists -and (Test-Path -LiteralPath (Join-Path $path '.git'))) {
            $o.RemoteUrl = (git -C $path remote get-url origin 2>$null) -join ''
            $o.Branch    = (git -C $path branch --show-current 2>$null) -join ''
            $o.Dirty     = [bool](git -C $path status --porcelain 2>$null)
            $up = git -C $path rev-list --count '@{u}..HEAD' 2>$null
            $o.Unpushed  = if ($LASTEXITCODE -eq 0) { [int]$up } else { -1 }  # -1 = 沒有 upstream
        }
        [pscustomobject]$o
    }
    $out = Join-Path $OutDir "copilot-projects-$env:COMPUTERNAME.json"
    [ordered]@{ Computer = $env:COMPUTERNAME; User = $env:USERNAME; ScannedAt = (Get-Date).ToString('s'); Projects = $items } |
        ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $out -Encoding UTF8
    $items | Format-Table Kind, Name, Branch, Dirty, Unpushed -AutoSize
    $warn = $items | Where-Object { $_.Dirty -or $_.Unpushed -ne 0 -and $_.Kind -eq 'repository' }
    if ($warn) { Write-Warning "以下 repo 有未 commit 或未 push 的變更，還原時不會帶過去：`n  $(($warn.Path) -join "`n  ")" }
    Write-Host "`n已輸出：$out" -ForegroundColor Green
    return
}

if ($Restore) {
    if (-not $File) { throw "請指定 -File" }
    $data = Get-Content -LiteralPath $File -Raw -Encoding UTF8 | ConvertFrom-Json
    $manual = @()
    foreach ($p in $data.Projects) {
        $path = $p.Path -replace '/', '\'
        if ($ReplaceFrom -and $path.StartsWith(($ReplaceFrom -replace '/', '\'), 'OrdinalIgnoreCase')) { $path = $ReplaceTo + $path.Substring($ReplaceFrom.Length) }
        if (Test-Path -LiteralPath $path) { Write-Host "[已存在] $path" -ForegroundColor DarkGray; continue }
        if ($p.Kind -eq 'repository' -and ($p.RemoteUrl -or $p.GitHubRepo)) {
            $url = if ($p.RemoteUrl) { $p.RemoteUrl } else { "https://github.com/$($p.GitHubRepo).git" }
            if ($PSCmdlet.ShouldProcess($path, "git clone $url")) {
                New-Item -ItemType Directory -Force (Split-Path $path) | Out-Null
                git clone $url $path
                if ($LASTEXITCODE -eq 0 -and $p.Branch) { git -C $path checkout $p.Branch 2>$null }
            }
        } else { $manual += $path }
    }
    if ($manual) { Write-Warning "以下資料夾需手動複製：`n  $($manual -join "`n  ")" }
    Write-Host "`n完成。請在 Copilot App 用「Add repository / folder」重新加入以上路徑。" -ForegroundColor Green
    return
}

Get-Help $PSCommandPath -Examples
