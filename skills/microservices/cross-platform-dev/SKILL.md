---
name: cross-platform-dev
description: "Use when scripts must run on both Linux and Windows."
version: 1.0.0
author: Hermes Agent
license: MIT
platforms: [linux, macos, windows]
metadata:
  hermes:
    tags: [windows, linux, bash, powershell, wsl, docker-desktop, line-endings, portability]
    related_skills: [local-docker-stacks, ci-cd-pipelines, git-workflow, go-microservices]
---

# Cross-platform development: Linux and Windows

Concrete differences that bite when the team is on Windows, production is Linux, and CI is Ubuntu.
Facts marked (verified) were observed on this Windows 11 host: Git Bash (MSYS), Docker Desktop 29,
.NET 10 and Go 1.27.

## When to Use

- Writing scripts, Makefiles, Dockerfiles, entrypoints or CI steps that must work on both
- A command works for a Linux teammate but fails on Windows (or vice versa)
- Docker Desktop, WSL2, CRLF, path, signal or port problems
- Don't use for: application-level tuning (language skills)

## Shells: pick one per script and declare it

| Environment | Shell | Notes |
|---|---|---|
| Linux, macOS, CI (ubuntu-latest), WSL2 | `bash` | reference shell for scripts |
| Windows, Git Bash / MSYS | `bash` | POSIX tools, but path translation is limited (verified: MSYS conversion is disabled in this repo's tooling) |
| Windows, Terminal default | PowerShell 5.1 (`powershell`) or 7 (`pwsh`) | different syntax, different built-ins |

- Scripts start with `#!/usr/bin/env bash` and `set -euo pipefail`. Keep them POSIX-ish; avoid `[[ ]]` only if `/bin/sh` compatibility is needed — with bash shebang `[[ ]]` is fine.
- PowerShell equivalents for the usual POSIX calls: `ls`→`Get-ChildItem`, `cat`→`Get-Content`, `$VAR`→`$env:VAR`, `export X=1`→`$env:X = '1'`, `grep`→`Select-String`, `which`→`Get-Command`, `&&` only in pwsh 7 (use `;` + `$LASTEXITCODE` checks in 5.1).
- Test presence with `command -v tool >/dev/null || …` (POSIX), not `which`.

## Paths

- Inside bash on Windows the filesystem is `/c/Users/<user>/…`; native Windows programs (git, node, python, go, dotnet) want `C:/Users/<user>/…` with forward slashes. Path arguments are **not** auto-translated when conversion is disabled — a native tool given `/c/...` fails with `cannot change to` / `not found`.
- Never bake `/tmp` into anything a native Windows tool must read; use `$TMPDIR` (Hermes points it at its scratch dir) or `$LOCALAPPDATA/Temp`.
- `$HOME` is set in Git Bash; `$LOCALAPPDATA`, `$USERPROFILE` exist too. `~` expands in bash, not inside quoted strings.
- Quote paths with spaces (`"$LOCALAPPDATA/..."`); `Program Files` breaks unquoted commands everywhere.
- In application code: Go `filepath.Join`/`filepath.FromSlash`, C# `Path.Combine`; inside containers and URLs always `/`.
- Windows MAX_PATH 260: long `node_modules`/build paths fail — enable long paths (`git config --system core.longpaths true`, LongPathsEnabled registry) or keep checkouts short.

## Line endings and encoding

- Commit `.gitattributes` early:

```gitattributes
* text=auto eol=lf
*.bat eol=crlf
*.cmd eol=crlf
*.ps1 eol=crlf
*.sln eol=crlf
```

- A CRLF shell script fails on Linux with `/bin/bash^M: bad interpreter` — this is the classic "works on my Windows machine, container won't start" bug. `dos2unix` or `sed -i 's/\r$//'` fixes an existing file.
- Dockerfile `COPY` preserves CRLF; `RUN chmod +x entrypoint.sh` does not strip `\r`. Fix at the source via `.gitattributes`.
- UTF-8 **without BOM** everywhere. PowerShell 5.1 `Out-File -Encoding utf8` writes a BOM (breaks JSON/shell shebang parsers); use `[IO.File]::WriteAllText($p, $t, [Text.UTF8Encoding]::new($false))` or pwsh 7's `-Encoding utf8NoBOM`.
- Console code page on Windows is not UTF-8 by default (`chcp 65001` for a session); Python needs `PYTHONUTF8=1` for redirected output.

## Locale — do not parse localized output (verified)

- This host runs a Russian locale: `dotnet build` prints `Сборка успешно завершена`, `dotnet sln add` prints `Проект … добавлен в решение`. Any script that greps English CLI strings breaks here.
- Parse exit codes, use machine formats (`dotnet build -v q -nologo`, `--format json` on tools that offer it), or force the culture: `DOTNET_CLI_UI_LANGUAGE=en`, `LC_ALL=C`, `LANG=C`.

## Processes and signals

- Windows has no `SIGTERM`: `kill <pid>` in Git Bash force-terminates. Go services must listen for `os.Interrupt` in addition to `syscall.SIGTERM`:
  `signal.NotifyContext(ctx, os.Interrupt, syscall.SIGTERM)`.
- Killing a listener by port: Linux `ss -tlnp`/`lsof -i :8080`; Windows `netstat -ano | findstr :8080` then `taskkill /F /PID <pid>`. In Git Bash: `netstat -ano | grep LISTENING | grep ':8080 '` and `taskkill /F /PID <pid>` (single slash — MSYS conversion is off, `//F` is rejected).
- Do **not** background a server inside a foreground command in agent/tool scripts; start it as a separate background process, poll the port, then kill it.
- In containers your binary must be PID 1 in **exec form**: `ENTRYPOINT ["./app"]` (shell form wraps it in `/bin/sh -c` which swallows SIGTERM and the container is SIGKILLed after the grace period).

## Ports and Docker Desktop

- Docker Desktop must be running or the engine is unreachable: `npipe:////./pipe/dockerDesktopLinuxEngine: The system cannot find the file specified` means the daemon is not started (verified). Start Docker Desktop and poll `docker info` until it answers.
- `Bind for 0.0.0.0:5432 failed: port is already allocated` → another process owns it; override the port. `An attempt was made to access a socket in a way forbidden by its access permissions` → the port is inside a Windows excluded range (WinNAT/Hyper-V), e.g. 55432; check `netsh interface ipv4 show excludedportrange protocol=tcp` and pick a 15xxx port (verified: 15432 is safe here).
- WSL2 backend: bind mounts from `/mnt/c` are slow (9p); bind-mounting a repo for a file-watching dev server is painful. Keep the Linux-side copy in `~/` or use named volumes; Windows-side source is fine for build-once containers.
- WSL2 files under `/mnt/c` do not support chmod — `chmod +x` is a no-op; git may show all files as mode changes (`core.filemode=false` on Windows).
- Host networking differs: containers reach host services via `host.docker.internal` (works on Docker Desktop, not Linux by default).

## Makefiles and task runners

- GNU Make on Windows is not installed by default; if the repo has a `Makefile`, also provide a `Taskfile.yml` (Task) or just document raw commands. In VS Code, use `.vscode/tasks.json` with `"type": "process"` and plain `dotnet`/`go` commands — no shell chaining.
- `cmd.exe` and PowerShell do not understand `VAR=value cmd` prefixes; keep those only in bash scripts.
- CI (`ubuntu-latest`) is the arbiter: if it passes there and on Windows, you are done.

## Pitfalls

- `git config core.autocrlf true` (Windows default) + a `.gitattributes` with `eol=lf` → the file wins only if it is committed; otherwise checkouts get CRLF and CI breaks.
- Editors saving UTF-16 (Windows PowerShell `>` redirection writes UTF-16LE on PS 5.1) break JSON/YAML readers.
- `curl` in PowerShell 5.1 is `Invoke-WebRequest`'s alias, not curl — use `curl.exe`; in scripts prefer bash or `Invoke-RestMethod`.
- `timeout` exists in bash only; Windows `timeout` is a different program that waits for input.
- Paths starting with `/` passed to `docker run -v` are interpreted by the Docker Desktop client — use `C:/…` or `$(pwd -W)` in Git Bash.
- Comparing `GOOS`/`runtime.GOOS` or `OperatingSystem.IsWindows()` in tests to branch behaviour is fine, but never let behaviour differ silently between dev and prod.

## Verification

- The script runs in Git Bash, in `pwsh` (if it is polyglot PowerShell), and in a Linux container: `docker run --rm -v "$PWD":/w -w /w alpine sh -c 'command -v bash && bash ./script.sh'`.
- `git ls-files --eol | grep -v 'i/lf'` shows no unintended CRLF files staged for commit.
- A signal test: `docker stop -t 5` gives your app time to log a graceful shutdown message (proves exec-form entrypoint and signal handling).
