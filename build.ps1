param([string]$OutputPath)
$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
$src = Join-Path $root 'src'
$release = Join-Path $root 'release'
New-Item -ItemType Directory -Force -Path $release | Out-Null
$candidates = @(
    (Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'),
    (Join-Path $env:WINDIR 'Microsoft.NET\Framework\v4.0.30319\csc.exe')
)
$csc = $candidates | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
if (-not $csc) { throw 'Windows .NET Framework C# 컴파일러(csc.exe)를 찾지 못했습니다.' }
if ([string]::IsNullOrWhiteSpace($OutputPath)) {
    $output = Join-Path $release '어디까지올라가는거에요？.exe'
} else {
    $output = [IO.Path]::GetFullPath($OutputPath)
    $parent = Split-Path -Parent $output
    if (-not (Test-Path -LiteralPath $parent)) { New-Item -ItemType Directory -Force -Path $parent | Out-Null }
}
$arguments = @(
    '/nologo', '/target:winexe', '/optimize+', "/out:$output",
    '/reference:System.Windows.Forms.dll',
    '/reference:System.Drawing.dll',
    "/resource:$((Join-Path $src 'app.ps1')),WhereWillItGo.Script",
    "/resource:$((Join-Path $src 'WhereWillItGo-icon.ico')),WhereWillItGo.Icon",
    (Join-Path $src 'WhereWillItGoLauncher.cs')
)
& $csc @arguments
if ($LASTEXITCODE -ne 0) { throw "컴파일 실패: 종료 코드 $LASTEXITCODE" }
Write-Host "생성됨: $output"
