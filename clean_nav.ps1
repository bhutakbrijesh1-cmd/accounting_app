$content = Get-Content 'lib\main.dart'
$newContent = [System.Collections.Generic.List[string]]::new()
$skip = $false

for ($i = 0; $i -lt $content.Length; $i++) {
    $line = $content[$i]
    
    # Remove bottomNavigationBar line
    if ($line -match '^\s+bottomNavigationBar: _buildBottomNavBar\(\)') {
        continue
    }
    
    # Start skipping at _buildBottomNavBar
    if ($line -match '^\s+Widget _buildBottomNavBar\(\)' -or $line -match '^\s+Widget _buildNavItem\(') {
        $skip = $true
    }
    
    # Stop skipping when we hit _buildDrawerItem (the next real method)
    if ($skip -and $line -match '^\s+Widget _buildDrawerItem\(') {
        $skip = $false
    }
    
    if (-not $skip) {
        $newContent.Add($line)
    }
}

$newContent | Set-Content 'lib\main.dart'
Write-Host "Done. Lines: $($newContent.Count)"
