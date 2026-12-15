# Starts the chalk notes server on this PC (keep this window open, or use the scheduled task in GOAL.md).
Set-Location $PSScriptRoot
if (-not (Test-Path config.json)) { Copy-Item config.example.json config.json }
$env:PYTHONIOENCODING = "utf-8"
python chalk.py
