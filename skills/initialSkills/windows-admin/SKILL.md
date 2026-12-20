---
name: windows-admin
description: Windows administration and internals: PowerShell, services, registry, event logs, processes, networking, debugging. Use on Windows 10/11.
---

# Windows

## Triage (PowerShell)
- Info: `Get-ComputerInfo | Select OsName,OsVersion,OsBuildNumber`.
- Processes: `Get-Process | Sort CPU -desc | select -first 10`; `Get-CimInstance Win32_Process`.
- Services: `Get-Service`, `sc.exe qc <svc>`, `Get-WinEvent -LogName System -MaxEvents 50`.
- Network: `Get-NetTCPConnection`, `netstat -ano`, `Test-NetConnection host -Port 443`.
- Disk/health: `Get-Volume`, `sfc /scannow`, `DISM /Online /Cleanup-Image /RestoreHealth`.

## Registry
`Get-ItemProperty HKLM:\SOFTWARE\...`; export before editing: `reg export <key> backup.reg`. Never edit without a backup.

## Security / internals
- Sysinternals: Process Monitor, Process Explorer, Autoruns, Sysmon, `handle`, `procdump`.
- ETW: `logman`, `wpr`/`wpa`; events: `Get-WinEvent -FilterHashtable @{LogName='Microsoft-Windows-Sysmon/Operational'}`.
- Debugging: WinDbg/`cdb`; crash dumps `!analyze -v`, `lm`, `k`; driver tests in a VM with `bcdedit /set testsigning on`. Kernel work only in a VM.
- Named pipes: list with `[System.IO.Directory]::GetFiles("\\.\pipe\")`.

## Rules
- Run elevated only when required; state why.
- Show the command before anything modifying system state (registry, services, bcdedit, drivers).
- Prefer PowerShell over cmd; quote paths with spaces.
