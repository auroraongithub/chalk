# Shows a one-time code (QR) that links an iPhone to this PC's notes server. Valid for 10 minutes.
Set-Location $PSScriptRoot
$env:PYTHONIOENCODING = "utf-8"
python chalk.py link
