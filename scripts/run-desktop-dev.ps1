$ErrorActionPreference = "Stop"
Set-Location (Join-Path $PSScriptRoot "../apps/desktop")
if (-not (Get-Command npm -ErrorAction SilentlyContinue)) { throw "Node.js and npm are required." }
if (-not (Get-Command cargo -ErrorAction SilentlyContinue)) { throw "Rust stable and Cargo are required." }
if (-not (Test-Path "node_modules")) { npm install }
npm run tauri dev
