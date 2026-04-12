$content = Get-Content 'lib\login_page.dart' -Raw
$content = $content -replace 'const DashboardPage\(\)', 'const MainShell()'
$content | Set-Content 'lib\login_page.dart' -NoNewline
Write-Host "Done. Replacements made."
