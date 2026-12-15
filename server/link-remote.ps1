# Shows a one-time QR code that links an iPhone to the notes server on the home server. Valid for 10 minutes.
Set-Location $PSScriptRoot
$hostLine = (Get-Content deploy.local.sh | Select-String 'CHALK_SSH=').Line
$h = $hostLine.Split('=')[1].Trim('"', "'", ' ')
ssh $h 'cd ~/chalk-server && python3 chalk.py link --no-open'
$png = Join-Path $env:TEMP 'chalk-link.png'
scp "${h}:chalk-server/data/link.png" $png
Start-Process $png
