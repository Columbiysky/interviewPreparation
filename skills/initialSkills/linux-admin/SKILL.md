---
name: linux-admin
description: Linux administration and troubleshooting: systemd, logs, networking, permissions, processes, disks. Use on Linux/WSL2 hosts.
---

# Linux

## Triage order
1. `uname -a; cat /etc/os-release; uptime; free -h; df -h`
2. Processes: `ps aux --sort=-%cpu | head`, `top`/`htop`, `ss -tulpn`.
3. Services: `systemctl status <svc>`, `journalctl -u <svc> -b --no-pager -n 200`.
4. Kernel: `dmesg -T | tail -50`.
5. Disk/IO: `lsblk`, `du -xh / --max-depth=1 | sort -h`, `iostat -x 1 3`.

## Networking
`ip a`, `ip r`, `ss -tulpn`, `curl -v`, `dig`, `tcpdump -i any port X`, firewall: `ufw status` / `nft list ruleset`.

## Permissions & security
- `namei -l path`, `getfacl`, `chmod/chown` minimal; avoid `chmod 777`.
- Check `sudo -l`, SSH config (`PasswordAuthentication no`), updates (`apt`/`dnf`).
- Auditing/EDR-related: `auditctl -l`, `ausearch`, `strace -f -p <pid>`, `ltrace`, eBPF via `bpftrace`.

## systemd unit template
```
[Unit]
Description=My service
After=network-online.target
[Service]
ExecStart=/opt/app/app
Restart=on-failure
User=app
NoNewPrivileges=true
[Install]
WantedBy=multi-user.target
```
Destructive commands (`rm -rf`, `mkfs`, `dd`) require explicit user confirmation.
