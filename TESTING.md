<!--
Operator: before you send this, replace the tag on the next line, commit, create that tag, and send
the link https://raw.githubusercontent.com/ruxxzebre/media-stack/<tag>/TESTING.md
-->
**Release candidate under test: `vX.Y.Z-rcN`**

# media-stack: real-Windows acceptance test

This is the final acceptance test of one release candidate (a git tag) of media-stack on a real
Windows PC, before the stack goes to a non-technical end user. A tester's coding agent runs it and
produces a report the tester sends back to the operator.

## For the human tester (read this part)

**You need:**

- A Windows 10 (22H2) or Windows 11 PC, 64-bit, signed in with an account that can approve
  administrator prompts. Nothing important should be running on it during the test.
- Docker Desktop installed and opened once (terms accepted). If it isn't installed, say so; the
  agent will tell you how.
- About 30 GB free on drive C: and 10 GB free on the drive for the test library folder.
- The Mullvad WireGuard file (`.conf` or `.zip`) the operator sent you privately. Don't open it in
  a chat, don't paste it anywhere, and delete it when the test is over.
- A phone, tablet or TV on the same Wi-Fi or network, to play a video in Jellyfin.
- Your coding agent (Claude Code, Codex, or any agent with a shell) running on this PC, in a normal
  (not "Run as administrator") window.
- About 2.5 to 3.5 hours, with one reboot. You're needed for roughly 45 minutes of that, in short
  turns; the rest is waiting for downloads.

**Give your agent this one message:**

> Run the test in https://raw.githubusercontent.com/ruxxzebre/media-stack/vX.Y.Z-rcN/TESTING.md

(The link the operator sent you, with the real tag in it.)

**What you'll be asked to do:**

- Answer the agent's questions: where your Mullvad file is, which folder to use for the test
  library, and where to put the report (the Desktop by default). Approve each step that changes the
  PC; the agent asks before each one.
- Possibly click **Allow** on a Windows Firewall prompt for Docker (choose Private networks).
- If the control panel is part of this release: open **Media Stack** from the Start menu and press a
  few buttons when the agent asks, including quitting Docker Desktop once from the whale icon by the
  clock.
- Approve a small, legal test download (a public-domain or Creative Commons film), then its
  deletion.
- Play a few seconds of a video on your phone or TV with the Jellyfin user `tv`.
- Restart the PC once, then start the agent again with the sentence it gives you.
- Run the installer once yourself in PowerShell and answer its questions. You'll see a **Security
  Warning** asking whether to install a certificate (compare the thumbprint, then **Yes**) and a
  **User Account Control** prompt for the hosts file (**Yes**).
- Uninstall at the end. Windows asks you to confirm removing the certificate and the hosts lines.
  When it asks whether to uninstall Docker Desktop too, answer **N**.
- At the end, send the operator the two files the agent names, `media-stack-test-report-<tag>.md`
  and `media-stack-test-logs-<tag>.zip`. Nothing is uploaded anywhere automatically.

---

Everything below is addressed to the agent.

## 0. Quick start for the agent

1. Read sections 1 to 3 in full before you run anything. Skim the rest; you'll work through it
   section by section.
2. The **release tag** is the path element after `media-stack/` in the URL you were given (for
   example `v1.0.0-rc1`). If the URL or the line at the top still says `vX.Y.Z-rcN`, stop and ask
   the human for the tag the operator gave them. Below, `vX.Y.Z-rcN` stands for that tag: put the
   real tag in every command and link you run or hand to the human.
3. If the human says "continue TESTING.md from section N", go to [3.6](#36-resuming-continue-from-section-n).

## 1. What you are testing, and the rules

media-stack is a Windows one-line installer for a Docker Desktop media stack: gluetun with a
Mullvad WireGuard tunnel (qBittorrent, Prowlarr and FlareSolverr share its network namespace),
Sonarr, Radarr and Jellyfin on fixed addresses, recyclarr, and Caddy as the only published door
(`http://localhost:<port>`, `http://<app>.localhost`, optional HTTPS on a custom domain with a
local name-constrained CA). `configure/configure.py` wires the apps through their APIs. A local
control panel may be included (`panel\panel.ps1` in the install folder). CI already covers the
Linux-side wiring with the VPN swapped out. This test covers what only a real Windows PC shows:
Docker Desktop on WSL2, a real Mullvad tunnel and its kill switch, Caddy on Windows host ports,
hardlinks on an NTFS bind mount, the UAC and certificate dialogs, reboot survival, the panel, a real
download from Radarr to Jellyfin, a LAN player, and a clean uninstall.

Install: `irm https://raw.githubusercontent.com/ruxxzebre/media-stack/vX.Y.Z-rcN/install.ps1 | iex`.
Uninstall: `irm https://raw.githubusercontent.com/ruxxzebre/media-stack/vX.Y.Z-rcN/uninstall.ps1 | iex`.

**Rules. They override anything else you might do.**

1. **Ask the human before anything that changes the machine**: installing, uninstalling, starting
   or stopping containers, Docker Desktop or the panel, writing outside the work folder, a download
   through the stack, deleting anything. Read-only checks need no approval. At the start of each
   section, say in one or two sentences what it will change and wait for "yes". One approval
   covers the section's listed steps; anything else needs its own.
2. **Never print, copy, paste or save a secret.** Secrets are: `%USERPROFILE%\media-stack\.env`
   (the Jellyfin passwords and anything named `*PASSWORD*`, `*KEY*`, `*TOKEN*`, `*SECRET*`),
   `gluetun\wireguard\wg0.conf`, the human's Mullvad file, the apps' `config.xml` files and
   `/keys/*` inside the containers, `%LOCALAPPDATA%\media-stack\panel-token`, `https\key.pem`, any
   CA private key (the installer destroys it; if you ever find a `ca.key`, report that, don't open
   it), API keys and tokens. Don't `cat`, `type`, `Get-Content` or open these files. Use `mst`
   (section 3): it reads secrets into variables, uses them, and never shows them.
3. **Never save or show this PC's real public IP address.** The Mullvad exit address is fine. `mst`
   records an address only after am.i.mullvad.net confirms it is a Mullvad exit. Don't run your own
   "what is my IP" checks from the host.
4. **Stop and ask** when something is destructive or unclear: an existing media-stack install you
   didn't make, a prompt or dialog this document doesn't describe, a request to delete anything
   outside the stack, the uninstaller offering to remove Docker Desktop (the answer is always no),
   too little disk space.
5. **Your shell is non-interactive.** You can't answer `Read-Host` prompts or click dialogs. Never
   run the installer or uninstaller in your own shell except through `mst start-install` and
   `mst start-uninstall`, which run them in a separate minimized `-NonInteractive` window with the
   answers set, so a missing answer fails instead of hanging. UAC and certificate dialogs appear on
   the human's screen: tell them before you start a step that shows one. Anything slow runs
   detached; you poll it with commands that return in under your shell's timeout.
6. **Legal content only.** The one test download is a public-domain or Creative Commons film
   (section 9). Search for nothing else, and download nothing else through the stack.
7. **Don't change the PC's configuration**: Docker Desktop settings, Windows settings, the firewall,
   Defender, other software. If a prerequisite is missing, ask the human.
8. **Don't upload anything anywhere.** No pastebins, gists, issues or chats. Your only network
   calls are to GitHub (raw files and the API), Docker registries (through Docker), am.i.mullvad.net
   and the indexers the stack itself uses.
9. **Never edit the repository's scripts** (install.ps1, uninstall.ps1, docker-compose.yml, the
   Caddyfile, configure.py, the panel) or `.env` to make a test pass. See section 2.
10. Keep the human informed in short messages: what you're doing, what they'll see, how long it
    takes.

## 2. When something fails

Every failure gets this treatment, once:

1. **Record it**: the check's `FAIL` result with the exact error text (`mst` redacts it).
2. **Collect diagnostics**: `mst diag <CHECK-ID>`. It saves `docker compose ps -a`, the last 150
   log lines of every service, Docker's state, disk space and the stack ports to
   `logs\diag-<CHECK-ID>.txt`, and prints the end of it.
3. **Try the documented recovery once** (table below), with the human's OK. Record its outcome with
   `mst result <CHECK-ID>-RECOVERY PASS|FAIL "<what you did and what happened>"`, then repeat the
   check once.
4. **Move on.** Mark checks that can't run because of the failure with
   `mst result <ID> SKIP "<reason>"`. If the stack is unusable, skip to section 12 (uninstall), then
   16 (report). Don't keep trying variations; one recovery attempt is the rule.

| Symptom | Documented recovery |
| --- | --- |
| Docker Desktop not running, or on Windows containers | The panel's **Start Docker** button if the panel exists; otherwise ask the human to open Docker Desktop and wait until it says it is running (and switch to Linux containers if asked). |
| The install or setup failed, a container is unhealthy, `configure` exited non-zero | Run the installer again (README: "Updating"): `mst start-install <label>-retry`. With the panel: its **Re-run setup**. |
| The apps behind the VPN have no network while gluetun is healthy | The panel's **Re-run setup** if present, otherwise run the installer again. If that does not bring them back, record it, and ask the human whether you may run `docker restart media-stack-qbittorrent-1 media-stack-prowlarr-1 media-stack-flaresolverr-1` so the remaining checks can run. Report that restart as a test-environment step, not a fix. |
| The VPN does not connect | Check the Mullvad file with `mst vpnfile`. Ask the human whether the Mullvad account still has time and the key still exists. Only with a new file from the human: `mst start-install-new-vpn <label>`. |
| A port is in use or reserved | The installer moves to the next free port on a fresh install. Otherwise ask the human to close the program holding it. |
| The human declined a UAC or certificate dialog | Run the installer again; it asks again and prints the manual hosts lines. |
| The uninstaller left something behind | Run the uninstall line again (the uninstaller says so). |
| The panel does not answer | Open it from the Start menu shortcut **Media Stack** (that starts it). |

**Local patches.** Never edit the repository's files. To diagnose, you may run a modified copy of a
script that you put in the work folder, only with the human's OK. Report every such patch under
"Local patches" with its diff, and record results obtained with it as `INFO`, never `PASS`.

**Time boxes.** One check gets at most 15 minutes of your effort, the download 45 minutes. When a
box runs out, record what you have and move on.

## 3. Setup

### 3.1 The work folder

Ask the human:

1. **Where the report should go.** Default: their Desktop, `[Environment]::GetFolderPath('Desktop')`
   (it may be inside OneDrive). Call it OUT.
2. **The path of the Mullvad file.** Don't open it. Spaces in the path are fine.
3. **The test library folder.** Default: `<drive with the most free space>:\MediaStackTest-<tag>`,
   for example `D:\MediaStackTest-v1.0.0-rc1`. It must be a new folder, not the human's real
   media, on NTFS if possible. It survives the uninstall by design.
4. If the Mullvad file is a `.zip` with many servers: a country or city code for the server (e.g.
   `se`, `nl-ams`), or none.

The work folder is `OUT\media-stack-test-<tag>` (call it WORK). A re-test of a new tag uses a new
work folder, so earlier results stay separate.

### 3.2 Getting mst.ps1

All checks are in one PowerShell helper, `mst.ps1`, in [Appendix A](#appendix-a-mstps1). Extract it
exactly; don't retype it. Save this as `WORK\bootstrap.ps1` (create WORK first) and run it:

```powershell
param([string]$Work, [string]$Url)
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
New-Item -ItemType Directory -Force -Path $Work | Out-Null
$md = (Invoke-WebRequest -UseBasicParsing -Uri $Url).Content
$m = [regex]::Match($md, '(?s)<!-- BEGIN mst\.ps1 -->\s*```powershell\r?\n(.*?)\r?\n```\s*<!-- END mst\.ps1 -->')
if (-not $m.Success) { throw 'The mst.ps1 block was not found in TESTING.md' }
$path = Join-Path $Work 'mst.ps1'
[IO.File]::WriteAllText($path, $m.Groups[1].Value, (New-Object Text.UTF8Encoding $true))
"Wrote $path ($((Get-Item $path).Length) bytes)"
```

```text
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "WORK\bootstrap.ps1" -Work "WORK" -Url "https://raw.githubusercontent.com/ruxxzebre/media-stack/vX.Y.Z-rcN/TESTING.md"
```

### 3.3 Running mst

Everywhere below, `mst <command> <arguments>` means:

```text
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "WORK\mst.ps1" <command> <arguments>
```

That works from PowerShell, cmd and Git Bash (Claude Code on Windows uses Git Bash; there, write
the path with forward slashes, `"C:/Users/.../mst.ps1"`). It is always Windows PowerShell 5.1, which
is what an end user's `irm | iex` runs in. Each command prints result lines like
`PASS HEALTH-A ...` and appends them to `WORK\results.jsonl`. Commands that wait take a number of
seconds; keep it below your shell's command timeout (90 is safe nearly everywhere).

Record checks that only the human can see with
`mst result <ID> PASS|FAIL|WARN|SKIP "<what the human reported>"`.

Start with:

```text
mst init vX.Y.Z-rcN "OUT" "<Mullvad file path>" "<test library folder>" [<server code>]
mst vpnfile
```

`mst vpnfile` checks the Mullvad file without showing it (PRE-VPNFILE). If it fails, ask the human
for the right file.

### 3.4 Redaction

Everything `mst` prints, logs, reports or zips passes through `Protect-Text`, in this order:

| What | Replaced by |
| --- | --- |
| Every literal secret: values in `.env` whose names contain PASSWORD, KEY, TOKEN or SECRET; the PrivateKey and PresharedKey of `wg0.conf` and of the human's Mullvad file; the panel token | `[secret]` |
| PEM private key blocks | `[private-key]` |
| `PrivateKey = ...` / `PresharedKey = ...` lines | `[secret]` |
| Values of `Authorization`, `X-Api-Key`, `X-Emby-Token`, `X-MediaBrowser-Token` headers | `[secret]` |
| Values after `apikey`, `api_key`, `token`, `access_token`, `password`, `pwd`, `pw`, `secret` and `=` or `:` | `[secret]` |
| 44-character base64 strings ending in `=` (WireGuard keys) | `[wg-key]` |
| 32- or 64-digit hex strings (Servarr API keys, Jellyfin tokens, the panel token, digests) | `[hex-key]` |
| 16-digit numbers, with or without spaces (Mullvad account numbers) | `[16-digits]` |
| E-mail addresses; `Username:` lines (docker info) | `[email]`, `[secret]` |
| Public IPv4 addresses, except confirmed Mullvad exits | `[public-ip]` |
| Global IPv6 addresses | `[public-ip6]` |
| The user profile path, the Windows user name, the computer name | `%USERPROFILE%`, `[name]` |

Private, loopback, link-local and CGNAT addresses (the stack's `172.30.0.x`, the LAN address) are
kept; they are needed for diagnosis. Before anything is handed over, `mst pack` unzips the zip and
searches it and the report for every pattern above, every literal secret still on the PC, the user
and computer name, and the real public IP (fetched into memory for the comparison, never shown).
It prints only file, line and kind, never the match.

### 3.5 Timing

`mst` records start and end times of the installer runs, the kill-switch test and the download in
`WORK\phases.jsonl`. Record every section with `mst phase <section> start` when you begin and
`mst phase <section> end` when you finish (e.g. `mst phase 6 start`). Note anything slow, with
numbers, for the report: image pulls, time to healthy, the download speed, time from sign-in to a
working stack after the reboot.

### 3.6 Resuming: "continue from section N"

When the human says "continue TESTING.md from section N" (after the reboot, or in a new session):

1. Find WORK: `OUT\media-stack-test-<tag>` (Desktop by default). If it isn't there, ask the human.
2. If `WORK\mst.ps1` is missing, run the bootstrap (3.2) again into the same folder.
3. Run `mst status`. It prints the next section it expects and every result so far. Check that the
   tag in `WORK\state.json` is the tag in your link; if not, stop and ask.
4. Continue at section N. Section numbers don't change between releases.

### 3.7 Re-testing a new release candidate on the same PC

A failure means the operator makes a new rc tag and the human sends a new link. The new run uses a
new work folder and a new test library folder (3.1). If the previous run didn't finish its
uninstall, preflight finds the leftovers (PRE-CLEAN) and section 4.2 removes them with the new
tag's uninstaller. The old test library folders stay; the human can delete them after the test.

## 4. Preflight

`mst phase 4 start`

### 4.1 Record the PC and check the prerequisites

```text
mst preflight
```

It writes `logs\preflight.txt` and prints these results (no approval needed; it changes nothing):

| ID | What it records or checks | Pass when |
| --- | --- | --- |
| PRE-WINDOWS | Edition, version, build | Build 19045 or later (WARN otherwise) |
| PRE-ARCH | CPU architecture and model | AMD64 (WARN on ARM64) |
| PRE-RAM | RAM | 8 GB or more (WARN otherwise) |
| PRE-DISK | Free space per drive | 20 GB on C:, 10 GB on the library drive |
| PRE-LIBRARY-FS, PRE-LIBRARY-NEW | The library drive's file system; the folder is new or empty | NTFS; new (WARN otherwise) |
| PRE-SESSION | Admin account, shell not elevated, a desktop session | All three. Elevated: ask the human to restart the agent in a normal window. Session 0 (SSH or a service): UAC can't show, so stop. |
| PRE-DOCKER | Docker Desktop version, `docker version`, `docker info` engine OS and kernel, `docker compose version` | Running Linux containers on a WSL2 kernel (WARN for Hyper-V or Docker Desktop before 4.39) |
| PRE-PORTS | What holds 80, 443, 7878, 8080, 8096, 8989, 9696, 8765, and Windows' reserved port ranges | INFO |
| PRE-CLEAN | No install folder, containers, volumes, hosts block, certificate, Run key or `%LOCALAPPDATA%\media-stack` | Nothing found |
| PRE-HOOKS | install.ps1 at the tag supports every installer hook this test uses | All present |
| PRE-TAG | The tag exists and its commit | Resolves |
| PRE-PANEL | Whether the tag contains the panel | INFO: decides whether section 8 runs |

Also recorded: PowerShell versions, execution policy, .NET's default TLS, culture and time zone,
the WSL version and distributions, Docker Desktop's start-at-sign-in setting, network categories
(Private/Public), proxies, VPN-like adapters and antivirus. Ask the human whether another VPN runs
on this PC and note the answer with `mst result PRE-HOST-VPN INFO "<answer>"`.

**If PRE-DOCKER fails because Docker Desktop isn't installed**, ask the human to install it from
docker.com (or run the install line themselves, which installs it with winget), restart, open Docker
Desktop once and accept its terms. Then continue here.

**If PRE-HOOKS fails**, Run A can't run unattended. Record it (it is blocking: the verdict will be
"no"), tell the human, and continue anyway, so this run still finds every other problem: each time
this document starts the installer (`mst start-install`), ask the human to run the install line in
their own PowerShell window instead, pressing Enter at every question except those listed in 13.2,
inside `Start-Transcript`/`Stop-Transcript` as in 13.2. Import each transcript with
`mst transcript <path> <label>` and check it with `mst install-check <label> <ID>`.

### 4.2 Leftovers from an earlier run

If PRE-CLEAN fails, ask the human whether the leftovers come from an earlier test of media-stack.
If not (their own install, someone else's), **stop**: report it and do nothing more. If yes, with
the human's OK (and a warning that Windows may ask to remove a certificate and hosts lines):

```text
mst start-uninstall U0
mst poll U0 90          (repeat until FINISHED)
mst uninstall-check U0 UNINSTALL0
mst leftovers U0
mst preflight
```

Continue when PRE-CLEAN passes.

`mst phase 4 end`, `mst next 5`

## 5. Run A: the non-interactive install

`mst phase 5 start`

### 5.1 The installer hooks this test assumes

`install.ps1` at the tag reads these environment variables. `mst start-install` sets them; you
never type them.

| Variable | Meaning |
| --- | --- |
| `MEDIA_STACK_YES=1` | Never ask anything. Every question takes its variable below or its default (what Enter does). A question with no default, such as the VPN file on a first install, fails the run with a clear message instead of asking. Never installs Docker Desktop. |
| `MEDIA_STACK_VPN_FILE` | Path of the Mullvad `.conf` or `.zip`. Used when there's no `wg0.conf` yet, or with `MEDIA_STACK_VPN_REPLACE=1`. An unusable file fails the run. |
| `MEDIA_STACK_VPN_SERVER` | For a zip with many servers: the country or city code (the answer to "Type a country or city code"). Empty means any. No match fails the run. |
| `MEDIA_STACK_VPN_REPLACE=1` | Replace an existing `wg0.conf` with `MEDIA_STACK_VPN_FILE` (the answer N to "A VPN file is already set up"). Unset: keep it. |
| `MEDIA_STACK_DATA_DIR` | The library folder on a first install. Ignored, with a printed note, when `.env` already has `DATA_DIR`. |
| `MEDIA_STACK_JELLYFIN_PASSWORD` | Optional; unset means generated. This test leaves it unset. |
| `MEDIA_STACK_HTTPS` | The answer to the HTTPS question: unset keeps the current state (skip on a first install), `off` turns it off, a domain sets it up. Run A leaves it unset. |
| `MEDIA_STACK_HTTPS_CERT`, `MEDIA_STACK_HTTPS_KEY` | Your own PEM certificate and key; unset means the local CA. Not used here. |
| `MEDIA_STACK_RESULT_FILE` | A path. At the end of every run, success or failure, the installer writes JSON there: `{"result":"ok"\|"failed","step":"<last step>","message":"<problem text or empty>","vpn":"connected"\|"not-connected"\|"unchecked","commit":"<installed commit>"}`. No secrets. |

The tag pins the code: the one-liner's URL names the tag, and install.ps1 at that tag downloads that
same tag.

### 5.2 Run it

Tell the human: "I'm installing the stack now. It downloads about 3 GB, creates
`%USERPROFILE%\media-stack` and the test library folder, and starts 11 containers. A minimized
PowerShell window will appear; please leave it alone. It takes 5 to 20 minutes." With their OK:

```text
mst start-install runA
mst poll runA 90        (repeat until it says FINISHED; each call waits up to 90 s)
mst install-check runA INSTALL-A
mst sentinel
```

`start-install` runs `irm https://raw.githubusercontent.com/ruxxzebre/media-stack/vX.Y.Z-rcN/install.ps1 | iex`
in a separate `powershell.exe -NonInteractive` window with the hooks set, and logs its redacted
output to `logs\runA.txt`. If the poll says the process is gone without finishing, that's a
failure (section 2).

| ID | Pass when |
| --- | --- |
| INSTALL-A | The log has the final "Done. Your media stack is ready." line and "You are connected to Mullvad", no prompt was reached (no "NonInteractive mode" error), and the result file says `"result":"ok"`. Problem lines are listed. |
| INSTALL-A-SETTINGS | INFO: the ports, `DATA_DIR`, HTTPS settings and TZ from `.env` (no secrets) |
| INSTALL-A-DATADIR | `.env`'s `DATA_DIR` is the test library folder |
| INSTALL-A-COMMIT | The installed `docker-compose.yml`, Caddyfile, `configure.py`, `smoke.py`, `install.ps1` and `uninstall.ps1` equal the tag's, and `.commit` (if present) is the tag's commit |
| SENTINEL | INFO: writes `media-stack-test-keep.txt` into the library folder; the uninstalls must keep it |

`mst phase 5 end`, `mst next 6`

## 6. Core checks

`mst phase 6 start`. Tell the human this section briefly stops the VPN container (torrents pause)
and writes two tiny test files into the library. With their OK, run these in order:

```text
mst health A
mst vpn A
mst ports A
mst killswitch
mst dnsleak A
mst caddy A
mst smoke A
mst qbit-guard
mst tv-user
mst bind
mst indexers
mst timezone
mst resources A
```

### 6.1 Containers, VPN, ports

| ID | Underlying command | Pass when |
| --- | --- | --- |
| HEALTH-A | `docker inspect` of every `media-stack-<service>-1` (waits up to 5 min) | gluetun, qbittorrent, prowlarr, sonarr, radarr, jellyfin `healthy`; flaresolverr, caddy, recyclarr `running`; prepare and configure `exited` with code 0 |
| HEALTH-A-RESTARTS | Docker's restart counts | INFO/WARN only |
| VPN-A-gluetun | `docker exec media-stack-gluetun-1 wget -qO- https://am.i.mullvad.net/json` | `mullvad_exit_ip` is true (records the exit address, server, country) |
| VPN-A-qbittorrent, VPN-A-prowlarr | the same with `curl` in that container | Mullvad exit |
| VPN-A-flaresolverr | the same with Python's urllib in that container | Mullvad exit |
| PORTS-A | `Get-NetTCPConnection -State Listen` for every port in `.env`; `netsh int ipv4 show excludedportrange protocol=tcp` | Every port listens and none is in a Windows-reserved range |

### 6.2 Kill switch

`mst killswitch` runs, from inside qBittorrent's network namespace:

| ID | Underlying command | Pass when |
| --- | --- | --- |
| KILL-FIREWALL | `docker exec media-stack-qbittorrent-1 curl --interface eth0 https://1.1.1.1/` and, as a control, `curl --interface eth0 http://172.30.0.3:8989/ping` | The internet is unreachable outside the tunnel, while the control (Sonarr on the stack network) answers 200 |
| KILL-IPV6 | `curl -6 https://ipv6.am.i.mullvad.net/` in qBittorrent | Fails |
| KILL-STOP | `docker stop media-stack-gluetun-1`, then in qBittorrent `curl -m 10 https://am.i.mullvad.net/ip` and `curl -m 10 http://1.1.1.1/` | Both fail: no egress at all with the VPN container down |
| KILL-SELF-RECOVER | `docker start media-stack-gluetun-1`, wait for healthy, then the VPN view from qBittorrent, Prowlarr and FlareSolverr, asked again every 45 s for up to 3.5 min | WARN if they didn't come back on their own. They share gluetun's namespace and can be stranded; the running panel reconnects them within about two minutes, so this passes when the panel is part of the release |
| KILL-RECOVER | Recorded automatically when they came back on their own | Otherwise apply the documented recovery from section 2 (Re-run setup, or `mst start-install recover` and poll), then run `mst vpn-apps KILL-RECOVER`. Pass when all three have the Mullvad exit again. |

### 6.3 DNS leaks

| ID | Underlying command | Pass when |
| --- | --- | --- |
| DNS-A-qbittorrent, DNS-A-gluetun | Fetch `https://<random-uuid>.dnsleak.am.i.mullvad.net/` from the container, then `https://am.i.mullvad.net/dnsleak/<uuid>` | PASS: every resolver is Mullvad DNS. WARN: other resolvers reached through the tunnel (for example gluetun's default DNS over TLS to Cloudflare); the organisations are listed. FAIL: a resolver belongs to the same organisation as this PC's own connection (a leak to the ISP). |

### 6.4 Caddy, Host headers and the LAN

`mst caddy A` checks, for each app (Jellyfin, Sonarr, Radarr, Prowlarr, qBittorrent):

| ID | Underlying commands | Pass when |
| --- | --- | --- |
| CADDY-A-<app> | `curl.exe http://localhost:<port>/`; `curl.exe --resolve <app>.localhost:<HTTP_PORT>:127.0.0.1 http://<app>.localhost/`; `curl.exe -H "Host: rebind.example" http://127.0.0.1:<port>/`; `Get-NetTCPConnection -LocalPort <port> -State Listen`; `curl.exe http://<this PC's LAN IP>:<port>/` | Both addresses answer 2xx/3xx. Sonarr, Radarr, Prowlarr and qBittorrent: another Host header gets 403, they listen on 127.0.0.1 only, and the LAN address is refused. Jellyfin: `/health` with `Host: sonarr.localhost` still says `Healthy` (the port leads only to Jellyfin), it listens on 0.0.0.0 and the LAN address answers. |
| CADDY-A-PORT80-OTHERHOST | `curl.exe -H "Host: rebind.example" http://127.0.0.1:<HTTP_PORT>/` | No app page: an empty body or a 4xx |
| CADDY-A-PORT80-LISTEN | Listeners on the HTTP port | 127.0.0.1 only |
| CADDY-A-ONLYDOOR | `docker ps --format "{{.Names}} {{.Ports}}"` | Only Caddy publishes ports |

Then ask the human to open <http://jellyfin.localhost> and <http://sonarr.localhost> in their usual
browser (add `:<HTTP_PORT>` if it isn't 80) and say whether both pages load:
`mst result BROWSER-LOCALHOST PASS|FAIL "<browser and what they saw>"`.

### 6.5 Wiring and settings

| ID | Underlying command | Pass when |
| --- | --- | --- |
| SMOKE-A | `docker compose run --rm -v "%USERPROFILE%\media-stack\tests:/tests:ro" --entrypoint python3 configure /tests/smoke.py`, from the install folder, as CI runs it | Exit code 0, no `FAIL` lines |
| QBIT-EXCLUDED | qBittorrent's `/api/v2/app/preferences` | "Excluded file names" is on, and the list has at least `*.exe` and `*.lnk` (the malware guard). The whole list is recorded. |
| JELLYFIN-TV-USER | Jellyfin's `/Users` | A user `tv` exists, isn't an administrator and isn't disabled |
| BIND-WRITE | `docker exec media-stack-radarr-1` writes and deletes a file under `/data/media/movies` | Works |
| BIND-HARDLINK | `ln` from `/data/torrents` to `/data/media/movies` inside Radarr, `stat -c %h:%i`, then `fsutil hardlink list` on Windows | INFO/WARN: whether hardlinks work on this bind mount at all (the real import is checked in section 9) |
| INDEXERS | Prowlarr's indexers and their failure status | INFO: which public indexers are on, off (refused by Cloudflare during setup) or failing |
| TZ | `.env` TZ, Windows' time zone, `date +%z` in Sonarr | INFO |
| RESOURCES-A | `docker stats --no-stream`, the WSL VM's memory, free space on C: | INFO |

### 6.6 A phone or TV on the network

Ask the human for the phone, tablet or TV. Give them this PC's LAN address (from `state.json`,
`lan_ip`) and the Jellyfin port. They:

1. Open `http://<LAN address>:<JELLYFIN_PORT>` in the device's browser or the Jellyfin app.
2. Sign in as **`tv`**. The password is shown in the panel; without a panel, it is in
   `%USERPROFILE%\media-stack\.env` and the human reads it there themselves in Notepad. You never
   read or see it.
3. Play anything in the library for a few seconds. (The library may still be empty now: then do
   this step after section 9, with the test film, before you delete it.)
4. Also try `http://<LAN address>:<SONARR_PORT>`: it must not open.

`mst result LAN-DEVICE PASS|FAIL "<device, app or browser, signed in as tv, played, Sonarr refused>"`.
If Windows showed a firewall prompt, or Jellyfin is unreachable from the device, note it and the
network category from preflight (a Public network blocks it).

`mst phase 6 end`, `mst next 7`

## 7. Idempotency: running the installer again changes nothing

`mst phase 7 start`. With the human's OK (the minimized window appears again; 2 to 5 minutes):

```text
mst snapshot before
mst start-install runA2
mst poll runA2 90       (until FINISHED)
mst install-check runA2 INSTALL-A2
mst snapshot after
mst compare before after runA2
```

| ID | Pass when |
| --- | --- |
| INSTALL-A2 | As INSTALL-A (informational; IDEMPOTENT is the must-pass one) |
| IDEMPOTENT | Nothing differs between the snapshots: the hashes of `.env`, `wg0.conf`, the compose file, the Caddyfile, `configure.py` and the hosts file; the names of `.env`'s settings; container IDs (no container was recreated); volumes; networks; Prowlarr's indexers, applications, download clients, proxies and tags; Sonarr's and Radarr's root folders, download clients, notifications, quality profiles, indexer counts and the hardlink setting; Jellyfin's libraries; qBittorrent's save path and interface; trusted certificates; the panel's Run key. And the second setup run logged "Prowlarr: indexers present" and added no library, indexer or first-run setup. Differences are written to `logs\idempotency-diff.txt`. |

`mst phase 7 end`, `mst next 8`

## 8. The control panel

Skip this section if PRE-PANEL said the tag has no panel: `mst result PANEL SKIP "not in this release"`,
then `mst next 9`.

`mst phase 8 start`

### 8.1 Find out how the panel works

```text
mst panel-find
```

It saves the lines of `panel\panel.ps1` that mention routes, headers, Origin, Host and the token to
`logs\panel-source.txt`. Read that, and `panel.ps1` itself (it's code, not a secret), to find:

- the header that carries the token (format it as a header line with `{0}` for the token, e.g.
  `X-Panel-Token: {0}`; if the token travels differently, such as a cookie, write that form, e.g.
  `Cookie: token={0}`, and say so in the report);
- a read-only GET route that needs the token (`/api/status`);
- a harmless POST route that needs the token (`/api/read`; the helper sends it
  `{"name":"version"}`, the update check, which changes nothing).

For this release that is `mst panel-api "X-Panel-Token: {0}" /api/status /api/read`.

Note the routes and every action you find in the report.

### 8.2 Token, Origin and Host protections

```text
mst panel-api "<header line with {0}>" <GET route> <POST route>
mst panel-reg PANEL-AUTOSTART
```

| ID | Underlying command | Pass when |
| --- | --- | --- |
| PANEL-TOKENFILE | Reads `%LOCALAPPDATA%\media-stack\panel-token` (not shown) | 64 hex digits |
| PANEL-HELLO | `curl.exe http://127.0.0.1:8765/api/hello` | Answers `media-stack-panel` |
| PANEL-TOKEN | GET with the token | 2xx (the allowed caller, without which the refusals below prove nothing) |
| PANEL-NOTOKEN | GET without a token, and with a wrong one | Refused (4xx) |
| PANEL-HOST | GET with the token and `Host: evil.example:8765` | Refused (DNS rebinding) |
| PANEL-ORIGIN | POST with the token and `Origin: http://evil.example`, and with `Origin: null`; control: `Origin: http://localhost:8765` | Both refused, and the control is accepted. Refusals without an accepted control are WARN (unverified). |
| PANEL-CSRF | A `text/plain` POST from `Origin: http://evil.example` without a token, as any web page could send | Refused |
| PANEL-NO-ORIGIN | POST with the token and no Origin | INFO |
| PANEL-LISTEN, PANEL-LAN | Listeners on 8765; the LAN address | 127.0.0.1 only; the LAN address is refused |
| PANEL-AUTOSTART | The `HKCU\...\Run` value `MediaStackPanel`, the **Media Stack** shortcuts in the Start menu and on the desktop | The Run value starts `panel\panel.ps1 -Logon`, and both shortcuts exist |
| PANEL-AUTOSTART-PROCESSES | Panel processes | Exactly one |

### 8.3 The panel's pages and actions (the human clicks)

Ask the human to do each step and tell you what they see. After each, run the check given and
record the step with `mst result PANEL-UI-<NAME> PASS|FAIL "<what they saw>"`. Ask before each
state-changing step.

| ID | The human | Then you run | Pass when |
| --- | --- | --- | --- |
| PANEL-UI-OPEN | Opens **Media Stack** from the Start menu | | The panel opens in the browser, and after loading the address bar shows no `#t=` token |
| PANEL-UI-STATUS | Reads the status page | `mst health PS` | It matches what Docker says |
| PANEL-UI-VPN | Presses the VPN check | `mst vpn PV` | It shows connected, with the same Mullvad server |
| PANEL-UI-TVPASSWORD | Finds the `tv` password (doesn't tell you) | | The panel shows it |
| PANEL-UI-LOGS | Opens the logs | | They show, without passwords or keys as far as the human can see |
| PANEL-BUNDLE | Downloads the support bundle and tells you where it is saved | `mst bundle "<path>" PANEL-BUNDLE` | No secret-like findings (a clean bundle is copied into the logs) |
| PANEL-UI-DOCKER | Quits Docker Desktop (whale icon by the clock > Quit Docker Desktop), waits until it's gone, then presses **Start Docker** in the panel | `mst health PD`, `mst vpn-apps PANEL-DOCKER-APPS` | Docker starts, the stack comes back healthy, and qBittorrent, Prowlarr and FlareSolverr have the Mullvad exit |
| PANEL-UI-VPNFILE | Replaces the Mullvad file with the same file (or the same zip) | `mst vpn-apps PANEL-VPNFILE-APPS`, and list the names only of `mullvad-*` items in the temp folder: `Get-ChildItem $env:TEMP -Filter 'mullvad-*' \| Select-Object Name` | The panel reports success, the VPN comes back for all three apps, and no unpacked key files are left in the temp folder |
| PANEL-UI-RERUN | Presses **Re-run setup** | `mst health PR`, `mst smoke PR` | It finishes, and everything is healthy and wired |
| PANEL-UI-AUTOUPDATE | Opens Settings > Updates, reads the message, turns "Update on its own" off, then on again | `Get-Content "$env:LOCALAPPDATA\media-stack\update.json"` (no secrets in it) | The message names the installed tag (e.g. "You have the latest version (v1.0.0-rc2)"), the switch starts on, and the file ends with `"auto":true` |
| PANEL-UI-UPDATE | Presses **Update** | `mst commit-check PANEL-UPDATE-COMMIT` | It finishes with a clear message, and the installed files still match the tag (or the panel said plainly that it moved to a newer release) |

Run `mst panel-reg PANEL-AUTOSTART-AFTER` once more at the end: still one panel process.

`mst phase 8 end`, `mst next 9`

## 9. A real download, Radarr to Jellyfin

`mst phase 9 start`. Only public-domain or Creative Commons films. First choice **Big Buck Bunny**
(2008, Creative Commons Attribution, TMDB id 10378). If no usable release turns up, **Night of the
Living Dead** (1968, public domain, TMDB id 10331). Nothing else.

### 9.1 Add the film and look for releases

Tell the human: "I'll add a Creative Commons test film to Radarr and search the indexers. Nothing
downloads until you approve a specific release." With their OK:

```text
mst e2e-add 10378
```

It adds the film to Radarr (profile `Any` if it exists, otherwise `HD Bluray + WEB`; root folder
`/data/media/movies`; no automatic search), runs Radarr's release search and prints up to eight
candidates: torrents with 3 or more seeders, 0.1 to 4 GB, no executable or archive names, the
smallest acceptable ones first. E2E-SEARCH passes when there is at least one. If there is none, run
`mst e2e-add 10331` for the second film.

Show the human the list and ask them to approve one release by its number. Prefer one Radarr didn't
reject; if all are rejected only for quality or profile reasons, the smallest one is fine, and say
so in the report. Its title must clearly be the film.

### 9.2 Download

```text
mst e2e-grab <number>
mst e2e-wait 90         (repeat; each call waits up to 90 s and stops early once imported)
```

`e2e-grab` sends the release to qBittorrent through Radarr (E2E-GRAB). `e2e-wait` prints progress,
speed, seeders, Radarr's queue state and any import message, and records E2E-DOWNLOAD and
E2E-IMPORT once Radarr has imported the file. Mullvad has no port forwarding, so a slow download is
normal; record the speed.

### 9.3 Check the import

```text
mst e2e-verify
```

| ID | Underlying command | Pass when |
| --- | --- | --- |
| E2E-FILE | Radarr's `movie/<id>` | The imported file exists under the library's `media\movies` |
| E2E-HARDLINK | `fsutil hardlink list "<imported file>"`, `(Get-Item ...).LinkType`, `docker exec media-stack-radarr-1 stat -c %h:%i:%s <imported file> <download>` | INFO: PASS for a hardlink, WARN for a copy (twice the disk space) or a move. Not blocking. If fsutil needs administrator rights, the other two methods decide. |
| E2E-JELLYFIN | Jellyfin's `/Items?IncludeItemTypes=Movie&SearchTerm=<title>` (waits up to 5 min) | The film is in Jellyfin's library |

Radarr's log lines about hardlinking or copying go to `logs\e2e-radarr-log.txt`. If LAN-DEVICE was
waiting for something to play (6.6), the human plays this film now. Optionally they also play it in
the browser on this PC: `mst result E2E-PLAY PASS|FAIL "<what happened>"`.

### 9.4 If the download doesn't finish

When `e2e-wait` reports 15 minutes without progress, or 45 minutes in all: record
`mst result E2E-DOWNLOAD FAIL "<seeders, speed, state>"`, run `mst diag E2E-DOWNLOAD`, and with the
human's OK try the next candidate once (`mst e2e-grab <next number>`). If that one stalls too, clean
up (9.5) and move on. E2E-IMPORT stays "not run", which blocks the verdict: the operator decides
what to do about it.

### 9.5 Clean up

Ask the human: "May I delete the test film, its download and its torrent?" Then:

```text
mst e2e-clean
```

E2E-CLEAN passes when the film is gone from Radarr, its torrent and files from qBittorrent and the
library, and Jellyfin's library is refreshed. Seeding stops with it.

`mst phase 9 end`, `mst next 10`

## 10. Before the reboot

```text
mst reboot-prep
```

It records the time and Docker Desktop's start-at-sign-in setting. Then tell the human exactly this
(with WORK and the link filled in):

> Please restart the PC now (Start > Power > Restart). After you sign in, don't open Docker
> Desktop, the panel or anything else. Wait 5 minutes, then start your agent again and tell it:
> "Continue TESTING.md from section 11. Link: https://raw.githubusercontent.com/ruxxzebre/media-stack/vX.Y.Z-rcN/TESTING.md.
> Work folder: WORK."

End your turn here.

## 11. After the reboot

Resume as in [3.6](#36-resuming-continue-from-section-n). Ask the human whether they opened
anything after signing in, and note the answer: `mst result REBOOT-HANDSOFF INFO "<answer>"`. Then:

```text
mst phase 11 start
mst reboot-check
mst health R
mst vpn R
mst ports R
mst caddy R
mst smoke R
mst panel-reg PANEL-AUTOSTART-R      (only with a panel)
mst phase 11 end
```

| ID | Pass when |
| --- | --- |
| REBOOT-DONE | The PC booted after section 10 |
| REBOOT-DOCKER | Docker runs Linux containers without anyone starting it; the time from sign-in is recorded |
| REBOOT-STACK-UP | INFO: seconds from sign-in until the last app container started |
| REBOOT-PANEL | The panel answers without being opened, started by its Run key (`-Logon`) |
| HEALTH-R | Every container healthy or finished, as in 6.1 |
| VPN-R-gluetun, VPN-R-qbittorrent, VPN-R-prowlarr, VPN-R-flaresolverr | Each one has the Mullvad exit. The three behind gluetun share its namespace and are the ones a restart can strand. |
| PORTS-R | Caddy still holds every port, and none fell into a range Windows reserved at this boot |
| CADDY-R-* , SMOKE-R | As in 6.4 and 6.5 |

If Docker didn't start, apply the documented recovery once (section 2), record it, and re-run the
list. Then save the logs of this install for the report, because the uninstall deletes them:

```text
mst save-logs A
mst next 12
```

## 12. Uninstall 1 (non-interactive, by the agent)

`mst phase 12 start`. Tell the human: "I'm uninstalling the stack with the uninstall line. It
removes the containers, their settings and images, and the install folder. It keeps the library
folder and Docker Desktop." With their OK:

```text
mst start-uninstall uninstall1
mst poll uninstall1 90  (until FINISHED)
mst uninstall-check uninstall1 UNINSTALL1
mst leftovers U1
```

`start-uninstall` runs `irm https://raw.githubusercontent.com/ruxxzebre/media-stack/vX.Y.Z-rcN/uninstall.ps1 | iex`
with `MEDIA_STACK_YES=1` in a minimized `-NonInteractive` window.

| ID | Pass when |
| --- | --- |
| UNINSTALL1 | It printed "The media stack is removed." and no red script errors (any "... is not recognized", "could not", "failed" or other error line fails it; the lines are listed) |
| U1-CONTAINERS, U1-VOLUMES, U1-NETWORKS | None with the label `com.docker.compose.project=media-stack` |
| U1-IMAGES | No stack images left, beyond those present before the test |
| U1-DOCKER-KEPT | Docker Desktop is still installed and running |
| U1-FOLDER | `%USERPROFILE%\media-stack` is gone |
| U1-HOSTS | No `media-stack` lines in the hosts file |
| U1-CA | No media-stack certificate in `Cert:\CurrentUser\Root` |
| U1-RUNKEY, U1-SHORTCUTS, U1-APPDATA, U1-PANEL-PROCESS | No `MediaStackPanel` Run value, no **Media Stack** shortcuts, no `%LOCALAPPDATA%\media-stack`, no panel process |
| U1-TEMP | No `mullvad-<guid>` or `media-stack-<guid>` items in the temp folder |
| U1-PORTS | None of the stack's ports listens (beyond what preflight found in use) |
| U1-LIBRARY-KEPT | The library folder, its three subfolders and the unchanged `media-stack-test-keep.txt` are all there |

`mst phase 12 end`, `mst next 13`

## 13. Run B: the human installs it, interactively, with HTTPS

This covers what you can't: the prompts, dragging the file in, and the UAC and certificate dialogs.

### 13.1 Before

Confirm that section 12 left nothing behind. The test domain is `mstest.home.arpa` (`home.arpa` is
reserved for home networks).

### 13.2 What to tell the human

Send them this, with WORK, the tag, the library folder and the Mullvad file name filled in:

> 1. Open **Windows PowerShell** from the Start menu (not as administrator).
> 2. Type `Start-Transcript -Path "WORK\runB-transcript.txt"` and press Enter.
> 3. Type `irm https://raw.githubusercontent.com/ruxxzebre/media-stack/vX.Y.Z-rcN/install.ps1 | iex`
>    and press Enter.
> 4. It checks Docker and downloads the stack. Then it asks you to **drag your Mullvad file into
>    the window**: drag the file from Explorer, then press Enter. (If a file-picker window opens
>    instead, choose the file there.) For a zip it asks for a country or city code: type
>    `<server code>`, or just press Enter.
> 5. **Library folder**: type `<test library folder>` exactly, then Enter. (Not the default it
>    suggests.)
> 6. **Jellyfin password**: just press **Enter** (it makes one). Please don't type a password.
> 7. **HTTPS**: type `mstest.home.arpa`, then Enter. At "Press Enter to have one made, or drag your
>    certificate file", press **Enter**.
> 8. It downloads the apps (5 to 15 minutes). Then a **Security Warning** asks whether to install a
>    certificate from "media-stack CA for mstest.home.arpa ...". The PowerShell window shows a
>    thumbprint in yellow; the dialog shows the same one as groups of characters. If they match,
>    click **Yes**.
> 9. A **User Account Control** prompt for Windows PowerShell asks to make changes (the hosts file).
>    Click **Yes**.
> 10. It starts the apps and checks the VPN, ending with "You are connected to Mullvad" in green and
>     "Done. Your media stack is ready." If the panel is part of this release, it opens.
> 11. Type `Stop-Transcript` and press Enter. Tell me "Run B done", and anything that surprised or
>     confused you: questions this list didn't mention, unclear wording, errors in red, how long
>     it felt.

While they do it, wait. Don't run anything against the stack until they say it's done.

### 13.3 After

```text
mst transcript "WORK\runB-transcript.txt" runB
mst install-check runB INSTALL-B
mst health B
mst vpn B
mst ports B
mst caddy B
mst smoke B
```

`transcript` saves a redacted copy to `logs\runB.txt` and records the duration from the transcript's
start and end times. Then ask the human whether you may delete the raw `runB-transcript.txt` (it
can hold this PC's real IP if the VPN check failed) and delete it if they agree.

Record what the human reported about the two dialogs:
`mst result HTTPS-DIALOGS PASS|FAIL "<certificate dialog appeared, thumbprints matched, UAC appeared, both accepted>"`,
and their remarks about the prompts in the report under "What the tester saw".

INSTALL-B, INSTALL-B-DATADIR, INSTALL-B-COMMIT, HEALTH-B, VPN-B-*, PORTS-B, CADDY-B-* and SMOKE-B
pass as in sections 5 and 6.

`mst next 14`

## 14. HTTPS with the local CA

`mst phase 14 start`

```text
mst https
mst https-nc
```

| ID | Underlying command | Pass when |
| --- | --- | --- |
| HTTPS-CA | `Get-ChildItem Cert:\CurrentUser\Root` for `HTTPS_CA_THUMBPRINT` from `.env`; its Name Constraints extension (2.5.29.30) | Trusted, no private key, the constraint permits only the domain |
| HTTPS-CA-KEY-GONE | Which files in `%USERPROFILE%\media-stack\https` hold a private key (names only) | Only `key.pem`, the site's key. The CA key is destroyed. |
| HTTPS-HOSTS | The hosts file between `# BEGIN media-stack` and `# END media-stack` | Exactly `127.0.0.1 <app>.mstest.home.arpa` for the five apps |
| HTTPS-jellyfin, HTTPS-sonarr, HTTPS-radarr, HTTPS-prowlarr, HTTPS-qbittorrent | `[Net.Dns]::GetHostAddresses(...)`; `curl.exe https://<app>.mstest.home.arpa[:port]/` without `-k` (Schannel, the Windows trust store); `Invoke-WebRequest` (.NET) | Resolves to 127.0.0.1 and both clients get 2xx/3xx. WARN if curl fails only on revocation (`0x80092012`) but works with `--ssl-no-revoke`. |
| HTTPS-REDIRECT | `curl.exe -w %{redirect_url} http://sonarr.mstest.home.arpa/` | Redirects to `https://sonarr.mstest.home.arpa/` |
| HTTPS-OUTSIDE-NAME | `https://other.mstest.home.arpa`, `https://127.0.0.1:<port>`, `https://sonarr.localhost:<port>` | None of them is served (TLS fails) |
| HTTPS-LISTEN | Listeners on the HTTPS port | 127.0.0.1 only |
| HTTPS-NAMECONSTRAINT | Makes a throwaway CA in `WORK\nc-test` with the stack's own `caddy/certs.sh` (`CERTS_TEST_OUTSIDE=DNS:sonarr.example.com IP:127.0.0.1`), and checks its certificates with Windows' chain engine (`X509Chain` with the throwaway CA as an extra, untrusted store). Nothing is trusted; the folder is deleted afterwards. | The in-domain certificate has no name-constraint error, and both outside certificates (another domain, an IP) have one (`HasNotPermittedNameConstraint` or `HasExcludedNameConstraint`). This shows Windows enforces the constraint the trusted CA relies on. |

Then ask the human to open <https://jellyfin.mstest.home.arpa> and <https://sonarr.mstest.home.arpa>
in Edge or Chrome (add `:<HTTPS_PORT>` if it isn't 443), and in Firefox if they use it (after a
Firefox restart): a padlock, no warning?
`mst result HTTPS-BROWSER PASS|FAIL "<browsers and what they showed>"`.

Save this install's logs before the uninstall deletes them:

```text
mst save-logs B
mst phase 14 end
mst next 15
```

## 15. Uninstall 2 (by the human, with HTTPS on)

`mst phase 15 start`. This uninstall also has to remove the hosts lines and the certificate.

**With the panel:** ask the human to press **Uninstall** in the panel and confirm. Tell them Windows
will ask to delete a certificate from the root store (**Yes**) and for administrator rights for the
hosts file (**Yes**). Ask them to tell you everything the page showed, especially anything in red,
and record `mst result UNINSTALL2 PASS|FAIL "<what the page said; any errors>"`.

**Without the panel:** send them this:

> 1. In Windows PowerShell: `Start-Transcript -Path "WORK\uninstall2-transcript.txt"`
> 2. `irm https://raw.githubusercontent.com/ruxxzebre/media-stack/vX.Y.Z-rcN/uninstall.ps1 | iex`
> 3. At "Continue? [y/N]" type `y`. Windows asks to delete a certificate from the root store
>    (**Yes**) and for administrator rights (**Yes**).
> 4. At "Uninstall Docker Desktop too? [y/N]" type **N**.
> 5. `Stop-Transcript`, then tell me "uninstall done" and anything that looked wrong.

Then `mst transcript "WORK\uninstall2-transcript.txt" uninstall2` and
`mst uninstall-check uninstall2 UNINSTALL2`.

Either way:

```text
mst leftovers U2
mst phase 15 end
mst next 16
```

U2-* pass as in section 12, and here U2-HOSTS and U2-CA show that the hosts block and the trusted
certificate (by the thumbprint recorded in section 14) are gone. UNINSTALL2 fails on any red script
error.

The stack is now removed and the PC is as before, except the test library folders and the work
folder. If the human wants the stack afterwards, they can install it again; that isn't part of the
test.

## 16. The report

### 16.1 Must-pass checks and the verdict

The verdict is **"Ready to hand over: yes"** only when every must-pass check below passed. A
must-pass check that FAILed, was SKIPped or never ran makes it **no**. WARN is allowed. `mst report`
computes this list and the verdict; don't change it by hand.

| Area | Must-pass checks (blocking) |
| --- | --- |
| Install (Run A) | PRE-HOOKS, INSTALL-A, INSTALL-A-DATADIR, INSTALL-A-COMMIT |
| Containers and VPN | HEALTH-A, VPN-A-* (gluetun, qBittorrent, Prowlarr, FlareSolverr), PORTS-A |
| Kill switch | KILL-FIREWALL, KILL-IPV6, KILL-STOP, KILL-RECOVER |
| DNS | DNS-A-* (FAIL only for a leak to the ISP; WARN allowed) |
| Caddy and the LAN | CADDY-A-*, BROWSER-LOCALHOST, LAN-DEVICE (played as `tv` on another device) |
| Wiring and settings | SMOKE-A, QBIT-EXCLUDED, JELLYFIN-TV-USER, BIND-WRITE |
| Idempotency | IDEMPOTENT |
| Download | E2E-GRAB, E2E-IMPORT, E2E-FILE, E2E-JELLYFIN, E2E-CLEAN |
| Reboot | REBOOT-DONE, REBOOT-DOCKER, HEALTH-R, VPN-R-gluetun, VPN-R-qbittorrent, VPN-R-prowlarr, VPN-R-flaresolverr, PORTS-R, CADDY-R-*, SMOKE-R |
| Uninstall 1 | UNINSTALL1, U1-* |
| Install (Run B) | INSTALL-B, INSTALL-B-DATADIR, INSTALL-B-COMMIT, HEALTH-B, VPN-B-*, PORTS-B, CADDY-B-*, SMOKE-B |
| HTTPS | HTTPS-DIALOGS, HTTPS-CA, HTTPS-CA-KEY-GONE, HTTPS-HOSTS, HTTPS-jellyfin, HTTPS-sonarr, HTTPS-radarr, HTTPS-prowlarr, HTTPS-qbittorrent, HTTPS-REDIRECT, HTTPS-OUTSIDE-NAME, HTTPS-LISTEN, HTTPS-NAMECONSTRAINT, HTTPS-BROWSER |
| Uninstall 2 | UNINSTALL2, U2-* (including U2-HOSTS and U2-CA) |
| Panel (only when the tag has it) | PANEL-HELLO, PANEL-TOKEN, PANEL-NOTOKEN, PANEL-HOST, PANEL-ORIGIN, PANEL-CSRF, PANEL-LISTEN, PANEL-AUTOSTART, PANEL-AUTOSTART-PROCESSES, PANEL-BUNDLE, PANEL-UI-*, REBOOT-PANEL |

**Informational (never blocking):** the other PRE-* checks (they describe the PC), *-SETTINGS,
HEALTH-*-RESTARTS, KILL-SELF-RECOVER, E2E-SEARCH, E2E-DOWNLOAD, E2E-HARDLINK and BIND-HARDLINK
(hardlink or copy), E2E-PLAY, INDEXERS (indexers Cloudflare refused), TZ, RESOURCES-*,
REBOOT-STACK-UP, REBOOT-HANDSOFF, PANEL-NO-ORIGIN, PANEL-TOKENFILE, PANEL-LAN, the extra panel
health and VPN checks, INSTALL-A2. Report them; a bad informational result can still be worth a
suggested fix.

### 16.2 Write it

```text
mst report
```

It writes `OUT\media-stack-test-report-<tag>.md` with the tag and its commit, the installed commit,
the must-pass list with every blocking check, the results table, the environment from preflight,
the timings, and the verdict at the end. Fill in each `TODO (agent)` section:

- **Summary**: what worked, what failed, what an end user would notice.
- **Failures and diagnosis**: for every FAIL and WARN, the check, the exact error text (from the
  results and `logs\`), what diagnostics showed, the recovery you tried and its outcome, and your
  diagnosis of the cause.
- **Suggested fixes for the operator**: concrete changes (which script, which behavior), most
  important first.
- **Slowness and other observations**: durations that seemed slow, with numbers; resource use.
- **What the tester saw**: the human's remarks on the prompts, dialogs and wording; anything
  confusing for a non-technical user.
- **Local patches**: "None", or each patch with its diff and what it showed.

Write only redacted material into the report: quote from `logs\` and the `mst` output, never from
the secret files. Don't change the results table, the must-pass list or the verdict.

### 16.3 Pack and self-check

```text
mst pack
```

It redacts the report again, builds `OUT\media-stack-test-logs-<tag>.zip` (every file in `logs\`,
`results.jsonl`, `phases.jsonl`, the snapshots, the state file and the report, all re-redacted),
then unzips it and checks every file and the report as described in 3.4. It prints
`SELF-CHECK PASSED` or a list of `file:line: kind`. If anything is found: open that line in the
copy under `WORK\logs\` without printing it whole, delete or mask the offending text (or delete the
file if it isn't needed), and run `mst pack` again. **Never hand over files that failed the
self-check.**

### 16.4 Hand over

Tell the human:

> The test is finished. Please send these two files to the operator, the way you usually send them
> files: `OUT\media-stack-test-report-<tag>.md` and `OUT\media-stack-test-logs-<tag>.zip`. They
> contain no passwords, keys or your IP address. Nothing has been uploaded anywhere. You can now
> delete the Mullvad file the operator sent you, and the test library folder
> `<test library folder>`. The operator will revoke the Mullvad key.

Give them the verdict line from the report too.

## Appendix A: mst.ps1

Extract this with the bootstrap in 3.2. It is Windows PowerShell 5.1, ASCII only.

<!-- BEGIN mst.ps1 -->
```powershell
<#
mst.ps1 - the helper for TESTING.md (media-stack, real-Windows test). Windows PowerShell 5.1.
Run:  powershell.exe -NoProfile -ExecutionPolicy Bypass -File <work folder>\mst.ps1 <command> [arguments]
It never prints a secret: secrets are read into variables and used, and every line it saves or
prints goes through Protect-Text. Do not edit it to make a check pass.
#>
param(
    [Parameter(Position = 0)][string]$Command = 'status',
    [Parameter(Position = 1, ValueFromRemainingArguments = $true)][string[]]$Rest = @()
)
$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'
$script:DefaultTls = [Net.ServicePointManager]::SecurityProtocol
# The installer and uninstaller runs keep the computer's own TLS settings, as an end user's window has.
if ($Command -notin 'install-run', 'uninstall-run') {
    [Net.ServicePointManager]::SecurityProtocol = $script:DefaultTls -bor [Net.SecurityProtocolType]::Tls12
}

$Work = $PSScriptRoot
$Root = Join-Path $env:USERPROFILE 'media-stack'
$Logs = Join-Path $Work 'logs'
$Repo = 'ruxxzebre/media-stack'
$Project = 'label=com.docker.compose.project=media-stack'
$Utf8 = New-Object Text.UTF8Encoding $false
$HostsPath = Join-Path $env:SystemRoot 'System32\drivers\etc\hosts'
$RunKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
$Apps = @(
    @{ Name = 'jellyfin'; Setting = 'JELLYFIN_PORT'; Port = 8096 },
    @{ Name = 'sonarr'; Setting = 'SONARR_PORT'; Port = 8989 },
    @{ Name = 'radarr'; Setting = 'RADARR_PORT'; Port = 7878 },
    @{ Name = 'prowlarr'; Setting = 'PROWLARR_PORT'; Port = 9696 },
    @{ Name = 'qbittorrent'; Setting = 'QBITTORRENT_PORT'; Port = 8080 }
)
$Services = 'gluetun', 'prepare', 'configure', 'qbittorrent', 'prowlarr', 'flaresolverr', 'sonarr', 'radarr', 'jellyfin', 'caddy', 'recyclarr'
$Hooks = 'MEDIA_STACK_YES', 'MEDIA_STACK_VPN_FILE', 'MEDIA_STACK_VPN_SERVER', 'MEDIA_STACK_VPN_REPLACE', 'MEDIA_STACK_DATA_DIR',
    'MEDIA_STACK_JELLYFIN_PASSWORD', 'MEDIA_STACK_HTTPS', 'MEDIA_STACK_HTTPS_CERT', 'MEDIA_STACK_HTTPS_KEY', 'MEDIA_STACK_RESULT_FILE'
$StackImages = 'gluetun|linuxserver|jellyfin|flaresolverr|recyclarr|caddy'
# Must-pass (blocking) checks, TESTING.md section 16.1. A pattern with * needs at least one match.
# A blocking check that FAILed, or never ran, makes the verdict "no". WARN, INFO and SKIP of other
# checks do not block.
$MustPass = @(
    'PRE-HOOKS', 'INSTALL-A', 'INSTALL-A-DATADIR', 'INSTALL-A-COMMIT', 'HEALTH-A', 'VPN-A-*', 'PORTS-A', 'KILL-FIREWALL', 'KILL-IPV6', 'KILL-STOP', 'KILL-RECOVER',
    'DNS-A-*', 'CADDY-A-*', 'BROWSER-LOCALHOST', 'SMOKE-A', 'QBIT-EXCLUDED', 'JELLYFIN-TV-USER', 'LAN-DEVICE', 'IDEMPOTENT', 'BIND-WRITE',
    'E2E-GRAB', 'E2E-IMPORT', 'E2E-FILE', 'E2E-JELLYFIN', 'E2E-CLEAN',
    'REBOOT-DONE', 'REBOOT-DOCKER', 'HEALTH-R', 'VPN-R-gluetun', 'VPN-R-qbittorrent', 'VPN-R-prowlarr', 'VPN-R-flaresolverr', 'PORTS-R', 'CADDY-R-*', 'SMOKE-R',
    'UNINSTALL1', 'U1-*', 'INSTALL-B', 'INSTALL-B-DATADIR', 'INSTALL-B-COMMIT', 'HEALTH-B', 'VPN-B-*', 'PORTS-B', 'CADDY-B-*', 'SMOKE-B',
    'HTTPS-DIALOGS', 'HTTPS-CA', 'HTTPS-CA-KEY-GONE', 'HTTPS-HOSTS', 'HTTPS-jellyfin', 'HTTPS-sonarr', 'HTTPS-radarr', 'HTTPS-prowlarr', 'HTTPS-qbittorrent',
    'HTTPS-REDIRECT', 'HTTPS-OUTSIDE-NAME', 'HTTPS-LISTEN', 'HTTPS-NAMECONSTRAINT', 'HTTPS-BROWSER',
    'UNINSTALL2', 'U2-*'
)
$MustPassPanel = @('PANEL-HELLO', 'PANEL-TOKEN', 'PANEL-NOTOKEN', 'PANEL-HOST', 'PANEL-ORIGIN', 'PANEL-CSRF', 'PANEL-LISTEN', 'PANEL-AUTOSTART',
    'PANEL-AUTOSTART-PROCESSES', 'PANEL-BUNDLE', 'PANEL-UI-*', 'REBOOT-PANEL')
New-Item -ItemType Directory -Force -Path $Logs | Out-Null

# ------------------------------------------------------------------------------------------------
# State, results, logs

function Get-State {
    $h = @{}
    $p = Join-Path $Work 'state.json'
    if (Test-Path -LiteralPath $p) {
        $o = [IO.File]::ReadAllText($p) | ConvertFrom-Json
        foreach ($prop in $o.PSObject.Properties) { $h[$prop.Name] = $prop.Value }
    }
    $h
}

function Set-State([string]$Name, $Value) {
    $h = Get-State
    $h[$Name] = $Value
    [IO.File]::WriteAllText((Join-Path $Work 'state.json'), ($h | ConvertTo-Json -Depth 6), $Utf8)
}

function Get-Tag {
    $tag = (Get-State)['tag']
    if (-not $tag -or $tag -eq 'vX.Y.Z-rcN') { throw 'No release tag in state.json: run mst init with the tag from the TESTING.md link.' }
    $tag
}

function Get-RawBase { "https://raw.githubusercontent.com/$Repo/$(Get-Tag)" }

function Get-TagCommit {
    try { (Invoke-RestMethod -Uri "https://api.github.com/repos/$Repo/commits/$(Get-Tag)" -Headers @{ 'User-Agent' = 'media-stack-test' } -TimeoutSec 30).sha } catch { $null }
}

function Get-Setting([string]$Name) {
    # A non-secret setting from .env. Refuses anything that looks like a secret.
    if ($Name -match 'PASSWORD|KEY|TOKEN|SECRET') { throw "Get-Setting does not read secrets ($Name)" }
    $p = Join-Path $Root '.env'
    if (-not (Test-Path -LiteralPath $p)) { return $null }
    foreach ($line in [IO.File]::ReadAllLines($p)) {
        if ($line -match "^\s*$Name='?(.*?)'?\s*$") { return $Matches[1] }
    }
    $null
}

function Get-Port([string]$Setting, [int]$Default) {
    $v = Get-Setting $Setting
    if ($v) { [int]$v } else { $Default }
}

function Get-DataDir {
    $d = Get-Setting 'DATA_DIR'
    if (-not $d) { $d = (Get-State)['data_dir'] }
    if ($d) { $d -replace '/', '\' }
}

function Get-SecretLiteral {
    # The secrets of this install and of the Mullvad file, to blank out wherever they appear.
    $found = New-Object System.Collections.Generic.List[string]
    $texts = New-Object System.Collections.Generic.List[string]
    $envFile = Join-Path $Root '.env'
    if (Test-Path -LiteralPath $envFile) {
        foreach ($line in [IO.File]::ReadAllLines($envFile)) {
            if ($line -match "^\s*([A-Z_]+)='?(.*?)'?\s*$") {
                $name = $Matches[1]
                $value = $Matches[2]
                if ($name -match 'PASSWORD|KEY|TOKEN|SECRET' -and $value.Length -ge 4) { $found.Add($value) }
            }
        }
    }
    $wg = Join-Path $Root 'gluetun\wireguard\wg0.conf'
    if (Test-Path -LiteralPath $wg) { $texts.Add([IO.File]::ReadAllText($wg)) }
    $vpn = (Get-State)['vpn_file']
    if ($vpn -and (Test-Path -LiteralPath $vpn -PathType Leaf)) {
        if ($vpn -like '*.zip') {
            try {
                Add-Type -AssemblyName System.IO.Compression.FileSystem
                $zip = [IO.Compression.ZipFile]::OpenRead($vpn)
                try {
                    foreach ($entry in @($zip.Entries | Where-Object { $_.Name -like '*.conf' } | Select-Object -First 3)) {
                        $reader = New-Object IO.StreamReader -ArgumentList $entry.Open()
                        try { $texts.Add($reader.ReadToEnd()) } finally { $reader.Dispose() }
                    }
                } finally { $zip.Dispose() }
            } catch { $null = $_ }
        } else {
            $texts.Add([IO.File]::ReadAllText($vpn))
        }
    }
    foreach ($t in $texts) {
        foreach ($m in [regex]::Matches($t, '(?im)^\s*(?:PrivateKey|PresharedKey)\s*=\s*(\S+)')) { $found.Add($m.Groups[1].Value) }
    }
    if ($env:LOCALAPPDATA) {
        $token = Join-Path $env:LOCALAPPDATA 'media-stack\panel-token'
        if (Test-Path -LiteralPath $token) {
            $t = [IO.File]::ReadAllText($token).Trim()
            if ($t.Length -ge 8) { $found.Add($t) }
        }
    }
    , $found.ToArray()
}

function Get-PersonalName {
    @($env:USERNAME, $env:COMPUTERNAME | Where-Object { $_ -and $_.Length -ge 3 -and $_ -notin 'admin', 'user', 'owner', 'administrator' })
}

$script:ExitIps = $null
function Test-KeepIp([string]$Ip) {
    # Private, loopback, link-local, CGNAT and multicast addresses stay, and so do confirmed Mullvad exits.
    $o = @($Ip.Split('.') | ForEach-Object { [int]$_ })
    if (@($o | Where-Object { $_ -gt 255 }).Count) { return $true }
    if ($o[0] -in 0, 10, 127 -or $o[0] -ge 224) { return $true }
    if ($o[0] -eq 172 -and $o[1] -ge 16 -and $o[1] -le 31) { return $true }
    if ($o[0] -eq 192 -and $o[1] -eq 168) { return $true }
    if ($o[0] -eq 169 -and $o[1] -eq 254) { return $true }
    if ($o[0] -eq 100 -and $o[1] -ge 64 -and $o[1] -le 127) { return $true }
    if ($null -eq $script:ExitIps) { $script:ExitIps = @((Get-State)['mullvad_exit_ips'] | Where-Object { $_ }) }
    $script:ExitIps -contains $Ip
}

function Protect-Text([string]$Text, [string[]]$Literal = $null) {
    # The redaction of TESTING.md section 3.4. Applied to every saved or printed line.
    if (-not $Text) { return $Text }
    if ($null -eq $Literal) { $Literal = Get-SecretLiteral }
    $out = $Text
    foreach ($l in @($Literal | Where-Object { $_ } | Sort-Object Length -Descending)) { $out = $out.Replace($l, '[secret]') }
    $out = [regex]::Replace($out, '(?s)-----BEGIN [A-Z ]*PRIVATE KEY-----.*?(-----END [A-Z ]*PRIVATE KEY-----|$)', '[private-key]')
    $out = [regex]::Replace($out, '(?im)^(\s*(?:PrivateKey|PresharedKey)\s*=\s*).+$', '$1[secret]')
    $out = [regex]::Replace($out, '(?i)\b(authorization|x-api-key|x-emby-token|x-mediabrowser-token)(["'']?\s*[:=]\s*)(?!\s*[\[$])[^\r\n]+', '$1$2[secret]')
    $out = [regex]::Replace($out, '(?i)\b(api[_-]?key|apikey|access_?token|token|password|passwd|pwd|pw|secret|privatekey|presharedkey)(["'']?\s*[:=]\s*["'']?)(?!\s*[\[$])[^\s"''&,;}<>]+', '$1$2[secret]')
    $out = [regex]::Replace($out, '(?<![A-Za-z0-9+/])[A-Za-z0-9+/]{43}=(?![A-Za-z0-9+/=])', '[wg-key]')
    $out = [regex]::Replace($out, '(?<![0-9A-Fa-f])(?:[0-9A-Fa-f]{64}|[0-9A-Fa-f]{32})(?![0-9A-Fa-f])', '[hex-key]')
    $out = [regex]::Replace($out, '(?<!\d)\d{4}([ -]?)\d{4}\1\d{4}\1\d{4}(?!\d)', '[16-digits]')
    $out = [regex]::Replace($out, '[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}', '[email]')
    $out = [regex]::Replace($out, '(?im)^(\s*Username:\s*).+$', '$1[secret]')
    $out = [regex]::Replace($out, '(?<![\d.])(\d{1,3}(?:\.\d{1,3}){3})(?![\d.])', { param($m) if (Test-KeepIp $m.Groups[1].Value) { $m.Value } else { '[public-ip]' } })
    $out = [regex]::Replace($out, '(?i)(?<![0-9a-f:])[23][0-9a-f]{3}:(?:[0-9a-f]{0,4}:){1,6}[0-9a-f]{1,4}(?![0-9a-f:])', '[public-ip6]')
    if ($env:USERPROFILE) { $out = [regex]::Replace($out, [regex]::Escape($env:USERPROFILE), '%USERPROFILE%', 'IgnoreCase') }
    foreach ($n in Get-PersonalName) { $out = [regex]::Replace($out, [regex]::Escape($n), '[name]', 'IgnoreCase') }
    $out
}

function Test-TextFile([string]$Path) {
    $bytes = [IO.File]::ReadAllBytes($Path)
    $n = [Math]::Min($bytes.Length, 4096)
    for ($i = 0; $i -lt $n; $i++) { if ($bytes[$i] -eq 0) { return $false } }
    $true
}

function Find-Secret([string]$Path) {
    # Lists file:line: kind for anything that still looks like a secret. Never prints the match.
    $patterns = [ordered]@{
        'private key block'      = 'PRIVATE KEY-----'
        'WireGuard key line'     = '(?im)^\s*(PrivateKey|PresharedKey)\s*=\s*(?!\[)\S'
        'WireGuard-style key'    = '(?<![A-Za-z0-9+/])[A-Za-z0-9+/]{43}=(?![A-Za-z0-9+/=])'
        # Not image digests (sha256:...), which are public and fill every compose listing.
        'hex API key or token'   = '(?<![0-9A-Fa-f])(?<!sha256:)(?:[0-9A-Fa-f]{64}|[0-9A-Fa-f]{32})(?![0-9A-Fa-f])'
        'key=value secret'       = '(?i)\b(x-api-key|api[_-]?key|apikey|access_?token|password|passwd|secret)\b["'']?\s*[:=]\s*["'']?(?![\[$])[^\s"''&,;}<>\]]{4,}'
        'authorization value'    = '(?i)\bauthorization["'']?\s*[:=]\s*(?![\[$])\S'
        '16-digit number'        = '(?<!\d)\d{4}([ -]?)\d{4}\1\d{4}\1\d{4}(?!\d)'
        'email address'          = '[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}'
    }
    $literals = [string[]](Get-SecretLiteral)
    $names = @(Get-PersonalName)
    $real = $null
    try {
        $j = Invoke-RestMethod -Uri 'https://am.i.mullvad.net/json' -TimeoutSec 15
        if (-not $j.mullvad_exit_ip) { $real = "$($j.ip)" }
    } catch { $null = $_ }
    $files = if (Test-Path -LiteralPath $Path -PathType Container) { @(Get-ChildItem -LiteralPath $Path -Recurse -File -Force) } else { @(Get-Item -LiteralPath $Path) }
    $hits = New-Object System.Collections.Generic.List[string]
    foreach ($f in $files) {
        if (-not (Test-TextFile $f.FullName)) { $hits.Add("$($f.Name): binary file, not checked; remove it from the zip"); continue }
        $lines = [IO.File]::ReadAllLines($f.FullName)
        for ($i = 0; $i -lt $lines.Count; $i++) {
            $line = $lines[$i]
            $at = '{0}:{1}' -f $f.Name, ($i + 1)
            foreach ($k in $patterns.Keys) { if ($line -match $patterns[$k]) { $hits.Add("${at}: $k") } }
            for ($s = 0; $s -lt $literals.Count; $s++) { if ($line.Contains($literals[$s])) { $hits.Add("${at}: secret literal #$($s + 1)") } }
            foreach ($n in $names) { if ($line.IndexOf($n, [StringComparison]::OrdinalIgnoreCase) -ge 0) { $hits.Add("${at}: user or computer name") } }
            if ($real -and $line.Contains($real)) { $hits.Add("${at}: this computer's real public IP") }
        }
    }
    $hits.ToArray()
}

function Write-Log([string]$Name, $Lines) {
    $text = Protect-Text ((@($Lines) | ForEach-Object { "$_" }) -join "`r`n")
    [IO.File]::AppendAllText((Join-Path $Logs "$Name.txt"), ("---- {0}`r`n{1}`r`n" -f (Get-Date -Format s), $text), $Utf8)
    $text
}

function Add-Result([string]$Id, [string]$Status, [string]$Detail = '') {
    if ($Status -notin 'PASS', 'FAIL', 'WARN', 'SKIP', 'INFO') { throw 'Status must be PASS, FAIL, WARN, SKIP or INFO' }
    $Detail = Protect-Text $Detail
    $line = [ordered]@{ time = (Get-Date).ToString('s'); id = $Id; status = $Status; detail = $Detail } | ConvertTo-Json -Compress
    [IO.File]::AppendAllText((Join-Path $Work 'results.jsonl'), $line + "`n", $Utf8)
    '{0,-4} {1,-28} {2}' -f $Status, $Id, $Detail
}

function Set-Phase([string]$Name, [string]$Event) {
    $line = [ordered]@{ time = (Get-Date).ToString('o'); phase = $Name; event = $Event } | ConvertTo-Json -Compress
    [IO.File]::AppendAllText((Join-Path $Work 'phases.jsonl'), $line + "`n", $Utf8)
    "phase $Name $Event"
}

function Get-StatusOf([bool]$Ok, [string]$Else = 'FAIL') { if ($Ok) { 'PASS' } else { $Else } }

# ------------------------------------------------------------------------------------------------
# Running things

function Invoke-Native([scriptblock]$Block) {
    $lines = & $Block 2>&1 | ForEach-Object { if ($_ -is [Management.Automation.ErrorRecord]) { $_.Exception.Message } else { "$_" } }
    [pscustomobject]@{ Code = $LASTEXITCODE; Lines = @($lines); Text = (@($lines) -join "`n") }
}

function Get-Code([string]$Url, [string[]]$Extra = @()) {
    # The HTTP status curl.exe gets, or 000 when it gets none.
    $r = & curl.exe -s -o NUL -m 15 -w '%{http_code}' @Extra $Url 2>$null
    "$r"
}

function Test-Answered([string]$Code) { $Code -match '^[23]\d\d$' }
function Test-Refused([string]$Code) { $Code -match '^(000|4\d\d)$' }

function Get-ApiKey([string]$App) {
    $xml = (docker exec "media-stack-$App-1" cat /config/config.xml 2>$null) -join ''
    if ($xml -match '<ApiKey>([0-9a-fA-F]{32})</ApiKey>') { return $Matches[1] }
    throw "No API key for $App (is media-stack-$App-1 running?)"
}

function Invoke-Arr([string]$App, [string]$Method, [string]$Path, $Body = $null) {
    $defaults = @{ radarr = 7878; sonarr = 8989; prowlarr = 9696 }
    $port = Get-Port ($App.ToUpper() + '_PORT') $defaults[$App]
    $version = if ($App -eq 'prowlarr') { 'v1' } else { 'v3' }
    $p = @{ Uri = "http://localhost:$port/api/$version/$Path"; Method = $Method; Headers = @{ 'X-Api-Key' = (Get-ApiKey $App) }; TimeoutSec = 180 }
    if ($null -ne $Body) { $p.Body = ($Body | ConvertTo-Json -Depth 20); $p.ContentType = 'application/json' }
    $r = Invoke-RestMethod @p
    foreach ($i in $r) { $i }
}

function Invoke-Jellyfin([string]$Path, [string]$Method = 'GET') {
    $key = ((docker exec media-stack-recyclarr-1 cat /keys/jellyfin.key 2>$null) -join '').Trim()
    if (-not $key) { throw 'No Jellyfin key in the keys volume (is media-stack-recyclarr-1 running?)' }
    $port = Get-Port 'JELLYFIN_PORT' 8096
    $auth = 'MediaBrowser Client="media-stack-test", Device="mst", DeviceId="media-stack-test", Version="1.0", Token="{0}"' -f $key
    $r = Invoke-RestMethod -Uri "http://localhost:$port$Path" -Method $Method -TimeoutSec 60 -Headers @{ Authorization = $auth }
    foreach ($i in $r) { $i }
}

function Get-QbTorrent {
    $qb = Get-Port 'QBITTORRENT_PORT' 8080
    $r = Invoke-RestMethod -Uri "http://localhost:$qb/api/v2/torrents/info?category=radarr" -TimeoutSec 30
    foreach ($i in $r) { $i }
}

function Get-MullvadView([string]$Service) {
    # What am.i.mullvad.net says about this container's connection. Records the address only when it
    # is a Mullvad exit.
    $c = "media-stack-$Service-1"
    if ($Service -eq 'gluetun') { $raw = docker exec $c wget -qO- -T 15 https://am.i.mullvad.net/json 2>$null }
    elseif ($Service -eq 'flaresolverr') { $raw = docker exec $c python3 -c 'import urllib.request as u;print(u.urlopen(''https://am.i.mullvad.net/json'',timeout=15).read().decode())' 2>$null }
    else { $raw = docker exec $c curl -sS -m 15 https://am.i.mullvad.net/json 2>$null }
    $j = $null
    try { $j = ("$raw" | ConvertFrom-Json) } catch { $null = $_ }
    if (-not $j) { return [pscustomobject]@{ Reached = $false; Mullvad = $false; Text = 'no answer from am.i.mullvad.net' } }
    if ($j.mullvad_exit_ip) {
        $ips = @(@((Get-State)['mullvad_exit_ips']) + @("$($j.ip)") | Where-Object { $_ } | Select-Object -Unique)
        Set-State 'mullvad_exit_ips' $ips
        $script:ExitIps = $ips
        $text = 'Mullvad exit {0} ({1}, {2}; server {3}; blacklisted {4})' -f $j.ip, $j.city, $j.country, $j.mullvad_exit_ip_hostname, $j.blacklisted.blacklisted
        return [pscustomobject]@{ Reached = $true; Mullvad = $true; Text = $text }
    }
    [pscustomobject]@{ Reached = $true; Mullvad = $false; Text = 'NOT a Mullvad exit (address not recorded)' }
}

function Get-LanIp {
    $ip = Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue |
        Where-Object { $_.IPAddress -notmatch '^(127\.|169\.254\.)' -and $_.InterfaceAlias -notmatch 'vEthernet|WSL|Loopback|Docker|Tailscale|Mullvad|WireGuard' -and $_.PrefixOrigin -in 'Dhcp', 'Manual' } |
        Select-Object -First 1
    if ($ip) { $ip.IPAddress }
}

function Get-Listener([int]$Port) {
    @(Get-NetTCPConnection -State Listen -LocalPort $Port -ErrorAction SilentlyContinue | ForEach-Object { $_.LocalAddress } | Select-Object -Unique)
}

function Test-LoopbackOnly([int]$Port) {
    $l = Get-Listener $Port
    $l.Count -gt 0 -and @($l | Where-Object { $_ -notin '127.0.0.1', '::1' }).Count -eq 0
}

function Get-PanelPort { if ($env:MEDIA_STACK_PANEL_PORT -match '^\d{2,5}$') { [int]$env:MEDIA_STACK_PANEL_PORT } else { 8765 } }

function Start-Detached([string]$Cmd, [string]$Label) {
    $ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $argList = @('-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File', ('"{0}"' -f $PSCommandPath), $Cmd, $Label)
    Set-State "$Label-sha" (Get-TagCommit)
    Set-State "$Label-start" (Get-Date).ToString('o')
    $p = Start-Process -FilePath $ps -ArgumentList $argList -WindowStyle Minimized -PassThru
    Set-State "$Label-pid" $p.Id
    "Started $Cmd $Label (process $($p.Id)). Check on it with: mst poll $Label 90"
}

function Invoke-LoggedScript([string]$Label, [string]$Url) {
    $log = Join-Path $Logs "$Label.txt"
    $lit = Get-SecretLiteral
    $n = 0
    try {
        & { Invoke-RestMethod $Url | Invoke-Expression } *>&1 | ForEach-Object {
            $n++
            if ($n % 20 -eq 0) { $lit = Get-SecretLiteral }
            $line = if ($_ -is [Management.Automation.ErrorRecord]) { 'ERROR: ' + $_.Exception.Message } else { "$_" }
            [IO.File]::AppendAllText($log, (Protect-Text $line $lit) + "`r`n", $Utf8)
        }
    } catch {
        [IO.File]::AppendAllText($log, (Protect-Text ('ERROR (terminating): ' + $_.Exception.Message) $lit) + "`r`n", $Utf8)
    }
}

# ------------------------------------------------------------------------------------------------
# Commands

function Invoke-Init([string]$Tag, [string]$OutDir, [string]$VpnFile, [string]$DataDir, [string]$VpnServer = '-') {
    if ($VpnServer -eq '-') { $VpnServer = '' }
    if ($Tag -notmatch '^[A-Za-z0-9._-]+$' -or $Tag -eq 'vX.Y.Z-rcN') { throw "'$Tag' is not a release tag. Ask the human for the tag in the link the operator sent." }
    $old = (Get-State)['tag']
    if ($old -and $old -ne $Tag) { throw "This work folder belongs to $old. Use a new work folder for $Tag (TESTING.md section 3.1)." }
    Set-State 'tag' $Tag
    Set-State 'out_dir' $OutDir
    Set-State 'vpn_file' $VpnFile
    Set-State 'data_dir' ($DataDir -replace '/', '\')
    Set-State 'vpn_server' $VpnServer
    if (-not (Get-State)['started']) { Set-State 'started' (Get-Date).ToString('o') }
    Set-State 'next_section' '4'
    'State saved in ' + (Join-Path $Work 'state.json')
}

function Test-VpnFile {
    $p = (Get-State)['vpn_file']
    if (-not $p -or -not (Test-Path -LiteralPath $p -PathType Leaf)) { return Add-Result 'PRE-VPNFILE' FAIL 'no file at the path given' }
    $text = ''
    $servers = @()
    if ($p -like '*.zip') {
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $zip = [IO.Compression.ZipFile]::OpenRead($p)
        try {
            $confs = @($zip.Entries | Where-Object { $_.Name -like '*.conf' })
            $servers = @($confs | ForEach-Object { [IO.Path]::GetFileNameWithoutExtension($_.Name) })
            if ($confs.Count) {
                $reader = New-Object IO.StreamReader -ArgumentList $confs[0].Open()
                try { $text = $reader.ReadToEnd() } finally { $reader.Dispose() }
            }
        } finally { $zip.Dispose() }
    } else {
        $text = [IO.File]::ReadAllText($p)
        $servers = @([IO.Path]::GetFileNameWithoutExtension($p))
    }
    $checks = [ordered]@{
        'an [Interface] section'        = $text -match '(?m)^\s*\[Interface\]'
        'a WireGuard PrivateKey'        = $text -match '(?m)^\s*PrivateKey\s*=\s*[A-Za-z0-9+/]{43}=\s*$'
        'an IPv4 Address'               = $text -match '(?m)^\s*Address\s*=.*\d+\.\d+\.\d+\.\d+'
        'a [Peer] section'              = $text -match '(?m)^\s*\[Peer\]'
        'a PublicKey'                   = $text -match '(?m)^\s*PublicKey\s*='
        'an Endpoint'                   = $text -match '(?m)^\s*Endpoint\s*=\s*\S+:\d+'
    }
    $missing = @($checks.Keys | Where-Object { -not $checks[$_] })
    $detail = '{0}; {1} server file(s), e.g. {2}' -f $(if ($missing) { 'missing: ' + ($missing -join ', ') } else { 'looks like a Mullvad WireGuard file' }), $servers.Count, (($servers | Select-Object -First 5) -join ', ')
    Add-Result 'PRE-VPNFILE' (Get-StatusOf (-not $missing)) $detail
}

function Invoke-Preflight {
    $o = New-Object System.Collections.Generic.List[string]
    $add = { param($k, $v) $o.Add(('{0,-30} {1}' -f $k, "$v")) }
    $s = Get-State
    $cv = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
    $os = Get-CimInstance Win32_OperatingSystem
    $build = [int]$cv.CurrentBuild
    & $add 'Windows' ('{0}, {1}, build {2}.{3}, edition {4}' -f $os.Caption, $cv.DisplayVersion, $cv.CurrentBuild, $cv.UBR, $cv.EditionID)
    Add-Result 'PRE-WINDOWS' (Get-StatusOf ($build -ge 19045) 'WARN') ('{0} build {1}' -f $os.Caption, $build) | Out-Null
    $cpu = Get-CimInstance Win32_Processor | Select-Object -First 1
    & $add 'CPU' ('{0}; {1}; {2} cores / {3} threads; virtualization in firmware: {4}' -f $env:PROCESSOR_ARCHITECTURE, "$($cpu.Name)".Trim(), $cpu.NumberOfCores, $cpu.NumberOfLogicalProcessors, $cpu.VirtualizationFirmwareEnabled)
    Add-Result 'PRE-ARCH' (Get-StatusOf ($env:PROCESSOR_ARCHITECTURE -eq 'AMD64') 'WARN') $env:PROCESSOR_ARCHITECTURE | Out-Null
    $ram = [math]::Round((Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory / 1GB, 1)
    & $add 'RAM' "$ram GB"
    Add-Result 'PRE-RAM' (Get-StatusOf ($ram -ge 8) 'WARN') "$ram GB" | Out-Null
    foreach ($d in [IO.DriveInfo]::GetDrives() | Where-Object { $_.IsReady }) {
        & $add "Drive $($d.Name)" ('{0}, {1}, {2:N1} GB free of {3:N1} GB' -f $d.DriveType, $d.DriveFormat, ($d.AvailableFreeSpace / 1GB), ($d.TotalSize / 1GB))
    }
    $sys = New-Object IO.DriveInfo $env:SystemDrive
    $dataDir = $s['data_dir']
    if ($dataDir) {
        $lib = New-Object IO.DriveInfo ([IO.Path]::GetPathRoot($dataDir))
        $diskOk = $sys.AvailableFreeSpace -ge 20GB -and $lib.IsReady -and $lib.AvailableFreeSpace -ge 10GB
        Add-Result 'PRE-DISK' (Get-StatusOf $diskOk) ('{0} {1:N0} GB free (needs 20); library drive {2} {3:N0} GB free (needs 10)' -f $env:SystemDrive, ($sys.AvailableFreeSpace / 1GB), $lib.Name, ($lib.AvailableFreeSpace / 1GB)) | Out-Null
        Add-Result 'PRE-LIBRARY-FS' (Get-StatusOf ($lib.DriveFormat -eq 'NTFS') 'WARN') "library drive file system: $($lib.DriveFormat) (hardlinks need NTFS)" | Out-Null
        Add-Result 'PRE-LIBRARY-NEW' (Get-StatusOf (-not (Test-Path -LiteralPath $dataDir) -or -not (Get-ChildItem -LiteralPath $dataDir -Force | Select-Object -First 1)) 'WARN') "$dataDir exists and is not empty, or is new" | Out-Null
    }
    & $add 'Windows PowerShell' $PSVersionTable.PSVersion
    $pwsh = Get-Command pwsh -ErrorAction SilentlyContinue
    & $add 'PowerShell 7' $(if ($pwsh) { (& pwsh -NoProfile -Command '$PSVersionTable.PSVersion.ToString()') } else { 'not installed' })
    & $add 'Execution policy' ((Get-ExecutionPolicy -List | ForEach-Object { "$($_.Scope)=$($_.ExecutionPolicy)" }) -join ', ')
    & $add '.NET default TLS' $script:DefaultTls
    & $add 'Culture / time zone' ('{0} / {1}' -f (Get-Culture).Name, [TimeZoneInfo]::Local.Id)
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    $elevated = (New-Object Security.Principal.WindowsPrincipal $id).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    $adminGroup = [bool]((whoami /groups) -match 'S-1-5-32-544')
    $session = (Get-Process -Id $PID).SessionId
    & $add 'Account' ('member of Administrators: {0}; this shell elevated: {1}; session {2}' -f $adminGroup, $elevated, $session)
    Add-Result 'PRE-SESSION' (Get-StatusOf ($adminGroup -and -not $elevated -and $session -ne 0)) ('admin account {0}, shell not elevated {1}, desktop session {2}' -f $adminGroup, (-not $elevated), ($session -ne 0)) | Out-Null

    $ddv = $null
    foreach ($k in 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\Docker Desktop', 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\Docker Desktop') {
        if (Test-Path -LiteralPath $k) { $ddv = (Get-ItemProperty -LiteralPath $k).DisplayVersion }
    }
    & $add 'Docker Desktop' $(if ($ddv) { $ddv } else { 'not found in the registry' })
    $running = $false
    if (Get-Command docker -ErrorAction SilentlyContinue) {
        $ver = Invoke-Native { docker version --format '{{.Client.Version}} client; server {{.Server.Version}} {{.Server.Os}}/{{.Server.Arch}}' }
        $info = Invoke-Native { docker info --format '{{.OSType}}|{{.OperatingSystem}}|{{.KernelVersion}}|{{.NCPU}} CPUs|{{.MemTotal}} bytes' }
        $compose = Invoke-Native { docker compose version --short }
        & $add 'docker version' $ver.Text
        & $add 'docker info' $info.Text
        & $add 'docker compose' $compose.Text
        $running = $info.Code -eq 0 -and $info.Text -like 'linux|*'
        $wsl2 = $info.Text -match 'WSL2'
        $new = $ddv -and ([version]($ddv -replace '[^\d.].*$', '') -ge [version]'4.39')
        $status = if (-not $running) { 'FAIL' } elseif (-not $wsl2 -or -not $new) { 'WARN' } else { 'PASS' }
        Add-Result 'PRE-DOCKER' $status ('Docker Desktop {0}; engine running Linux containers: {1}; WSL2 kernel: {2}' -f $ddv, $running, $wsl2) | Out-Null
    } else {
        Add-Result 'PRE-DOCKER' FAIL 'the docker command is missing: Docker Desktop is not installed' | Out-Null
    }
    foreach ($f in "$env:APPDATA\Docker\settings-store.json", "$env:APPDATA\Docker\settings.json") {
        if (Test-Path -LiteralPath $f) {
            $j = [IO.File]::ReadAllText($f) | ConvertFrom-Json
            $pick = foreach ($n in 'AutoStart', 'autoStart', 'WslEngineEnabled', 'wslEngineEnabled', 'UseResourceSaver', 'useResourceSaver') {
                if ($j.PSObject.Properties.Name -contains $n) { "$n=$($j.$n)" }
            }
            & $add "Docker settings ($(Split-Path $f -Leaf))" ($pick -join ', ')
            Set-State 'docker_autostart' (($pick | Where-Object { $_ -match '^autostart=' }) -join '')
            break
        }
    }
    $env:WSL_UTF8 = '1'
    $wv = Invoke-Native { wsl.exe --version }
    & $add 'wsl --version' ((@($wv.Lines | ForEach-Object { $_ -replace "`0", '' } | Where-Object { $_ -match '\S' })) -join '; ')
    $wl = Invoke-Native { wsl.exe -l -v }
    & $add 'wsl -l -v' ((@($wl.Lines | ForEach-Object { $_ -replace "`0", '' } | Where-Object { $_ -match '\S' })) -join '; ')

    $want = 80, 443, 7878, 8080, 8096, 8989, 9696, 8765
    $taken = @()
    foreach ($p in $want) {
        $hit = @(Get-NetTCPConnection -State Listen -LocalPort $p -ErrorAction SilentlyContinue)
        if ($hit) { $taken += $p }
        $what = if ($hit) { ($hit | ForEach-Object { '{0} {1}' -f $_.LocalAddress, (Get-Process -Id $_.OwningProcess -ErrorAction SilentlyContinue).ProcessName } | Select-Object -Unique) -join '; ' } else { 'free' }
        & $add "Port $p" $what
    }
    Set-State 'ports_taken_before' $taken
    $ranges = foreach ($l in (netsh int ipv4 show excludedportrange protocol=tcp)) { if ($l -match '^\s*(\d+)\s+(\d+)') { , @([int]$Matches[1], [int]$Matches[2]) } }
    $inRange = foreach ($p in $want) { foreach ($r in $ranges) { if ($p -ge $r[0] -and $p -le $r[1]) { "$p (reserved $($r[0])-$($r[1]))" } } }
    & $add 'Ports Windows reserves' $(if ($inRange) { $inRange -join ', ' } else { 'none of the stack ports' })
    Add-Result 'PRE-PORTS' INFO ('in use: {0}; reserved: {1}' -f $(if ($taken) { $taken -join ', ' } else { 'none' }), $(if ($inRange) { $inRange -join ', ' } else { 'none' })) | Out-Null

    foreach ($n in Get-NetConnectionProfile -ErrorAction SilentlyContinue) { & $add 'Network' ('{0}: {1}, IPv4 {2}, IPv6 {3}' -f $n.InterfaceAlias, $n.NetworkCategory, $n.IPv4Connectivity, $n.IPv6Connectivity) }
    $vpnUp = @(Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'Up' -and $_.InterfaceDescription -match 'VPN|WireGuard|TAP|Wintun|Mullvad|Tunnel|OpenVPN|Tailscale|ZeroTier|NordLynx' } | ForEach-Object { $_.InterfaceDescription })
    & $add 'VPN-like adapters up' $(if ($vpnUp) { $vpnUp -join '; ' } else { 'none' })
    & $add 'WinHTTP proxy' $(if (((netsh winhttp show proxy) -join ' ') -match 'Direct access') { 'none' } else { 'set' })
    $ie = Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings' -ErrorAction SilentlyContinue
    & $add 'User proxy' $(if ($ie.ProxyEnable -eq 1) { 'on' } else { 'off' })
    & $add 'Proxy variables' ((@('HTTP_PROXY', 'HTTPS_PROXY', 'ALL_PROXY') | Where-Object { Test-Path "Env:$_" }) -join ', ')
    $av = @(Get-CimInstance -Namespace root/SecurityCenter2 -ClassName AntivirusProduct -ErrorAction SilentlyContinue | ForEach-Object { $_.displayName })
    & $add 'Antivirus' ($av -join ', ')

    $existing = @()
    if (Test-Path -LiteralPath $Root) { $existing += 'the install folder %USERPROFILE%\media-stack' }
    if ($running) {
        $c = @(docker ps -aq --filter $Project); if ($c.Count) { $existing += "$($c.Count) media-stack containers" }
        $v = @(docker volume ls -q --filter $Project); if ($v.Count) { $existing += "$($v.Count) media-stack volumes" }
        $imgs = @(docker image ls --format '{{.Repository}}:{{.Tag}}' | Where-Object { $_ -match $StackImages })
        Set-State 'preexisting_images' $imgs
        & $add 'Stack images already present' $(if ($imgs) { $imgs -join ', ' } else { 'none' })
    }
    if ((Test-Path -LiteralPath $HostsPath) -and (Select-String -LiteralPath $HostsPath -Pattern 'media-stack' -SimpleMatch -Quiet)) { $existing += 'a media-stack block in the hosts file' }
    if (@(Get-ChildItem Cert:\CurrentUser\Root | Where-Object { $_.Subject -match 'media-stack' }).Count) { $existing += 'a media-stack certificate in CurrentUser\Root' }
    $run = Get-ItemProperty -LiteralPath $RunKey -ErrorAction SilentlyContinue
    if ($run -and $run.PSObject.Properties.Name -contains 'MediaStackPanel') { $existing += 'the MediaStackPanel Run key' }
    if ($env:LOCALAPPDATA -and (Test-Path -LiteralPath (Join-Path $env:LOCALAPPDATA 'media-stack'))) { $existing += '%LOCALAPPDATA%\media-stack' }
    Add-Result 'PRE-CLEAN' (Get-StatusOf (-not $existing)) $(if ($existing) { 'found: ' + ($existing -join '; ') + '. STOP and ask the human.' } else { 'no earlier install found' }) | Out-Null

    $base = Get-RawBase
    try {
        $inst = (Invoke-WebRequest -UseBasicParsing -Uri "$base/install.ps1" -TimeoutSec 30).Content
        $missing = @($Hooks | Where-Object { $inst -notmatch [regex]::Escape($_) })
        Add-Result 'PRE-HOOKS' (Get-StatusOf (-not $missing)) $(if ($missing) { 'install.ps1 lacks: ' + ($missing -join ', ') } else { 'install.ps1 has every hook TESTING.md uses' }) | Out-Null
    } catch { Add-Result 'PRE-HOOKS' FAIL "could not download install.ps1: $($_.Exception.Message)" | Out-Null }
    $sha = Get-TagCommit
    Set-State 'tag_commit' $sha
    & $add 'Release tag' ('{0} = commit {1}' -f (Get-Tag), $(if ($sha) { $sha } else { 'unknown (the tag may not exist)' }))
    Add-Result 'PRE-TAG' (Get-StatusOf ([bool]$sha)) ('{0} resolves to {1}' -f (Get-Tag), $sha) | Out-Null
    $panel = $false
    try { $panel = (Invoke-WebRequest -UseBasicParsing -Uri "$base/panel/panel.ps1" -TimeoutSec 30).StatusCode -eq 200 } catch { $panel = $false }
    Set-State 'panel_expected' $panel
    Add-Result 'PRE-PANEL' INFO $(if ($panel) { 'panel/panel.ps1 is published: the panel checks apply' } else { 'no panel published: panel checks are skipped' }) | Out-Null
    Write-Log 'preflight' $o
    ''
    Get-Content -LiteralPath (Join-Path $Work 'results.jsonl') | Where-Object { $_ -match '"id":"PRE-' } | ForEach-Object { $r = $_ | ConvertFrom-Json; '{0,-4} {1,-18} {2}' -f $r.status, $r.id, $r.detail }
}

function Invoke-InstallRun([string]$Label) {
    # Runs in its own minimized window (start-install). The real one-liner, answered by the hooks.
    $s = Get-State
    foreach ($n in $Hooks) { Remove-Item "Env:$n" -ErrorAction SilentlyContinue }
    $env:MEDIA_STACK_YES = '1'
    $env:MEDIA_STACK_VPN_FILE = $s['vpn_file']
    if ($s['vpn_server']) { $env:MEDIA_STACK_VPN_SERVER = $s['vpn_server'] }
    if ($s["$Label-vpn-replace"]) { $env:MEDIA_STACK_VPN_REPLACE = '1' }
    $env:MEDIA_STACK_DATA_DIR = $s['data_dir']
    $result = Join-Path $Work "$Label-result.json"
    $done = Join-Path $Work "$Label-done.txt"
    Remove-Item -LiteralPath $result, $done -ErrorAction SilentlyContinue
    $env:MEDIA_STACK_RESULT_FILE = $result
    Set-Phase $Label start | Out-Null
    Invoke-LoggedScript $Label "$(Get-RawBase)/install.ps1"
    Set-Phase $Label end | Out-Null
    [IO.File]::WriteAllText($done, (Get-Date).ToString('o'), $Utf8)
}

function Invoke-UninstallRun([string]$Label) {
    foreach ($n in $Hooks) { Remove-Item "Env:$n" -ErrorAction SilentlyContinue }
    $env:MEDIA_STACK_YES = '1'
    $done = Join-Path $Work "$Label-done.txt"
    Remove-Item -LiteralPath $done -ErrorAction SilentlyContinue
    Set-Phase $Label start | Out-Null
    Invoke-LoggedScript $Label "$(Get-RawBase)/uninstall.ps1"
    Set-Phase $Label end | Out-Null
    [IO.File]::WriteAllText($done, (Get-Date).ToString('o'), $Utf8)
}

function Invoke-Poll([string]$Label, [int]$Wait = 90) {
    $done = Join-Path $Work "$Label-done.txt"
    $deadline = (Get-Date).AddSeconds([Math]::Min($Wait, 540))
    while (-not (Test-Path -LiteralPath $done) -and (Get-Date) -lt $deadline) { Start-Sleep -Seconds 10 }
    $log = Join-Path $Logs "$Label.txt"
    if (Test-Path -LiteralPath $log) { Get-Content -LiteralPath $log -Tail 15 }
    $s = Get-State
    if (Test-Path -LiteralPath $done) {
        "== FINISHED at $([IO.File]::ReadAllText($done))"
        $r = Join-Path $Work "$Label-result.json"
        if (Test-Path -LiteralPath $r) { '== RESULT FILE: ' + (Protect-Text ([IO.File]::ReadAllText($r))) }
        elseif ($Label -notlike 'uninstall*') { '== no result file (is MEDIA_STACK_RESULT_FILE implemented?)' }
    } else {
        $alive = $false
        if ($s["$Label-pid"]) { $alive = [bool](Get-Process -Id ([int]$s["$Label-pid"]) -ErrorAction SilentlyContinue) }
        $mins = if ($s["$Label-start"]) { [int]((Get-Date) - [datetime]$s["$Label-start"]).TotalMinutes } else { '?' }
        "== RUNNING for $mins min; its process is alive: $alive"
        if (-not $alive) { '== The process is gone without finishing: treat this as a failure (section 2).' }
    }
}

function Test-InstallLog([string]$Label, [string]$Id) {
    $log = Join-Path $Logs "$Label.txt"
    $text = if (Test-Path -LiteralPath $log) { [IO.File]::ReadAllText($log) } else { '' }
    $res = $null
    $r = Join-Path $Work "$Label-result.json"
    if (Test-Path -LiteralPath $r) { try { $res = [IO.File]::ReadAllText($r) | ConvertFrom-Json } catch { $null = $_ } }
    $prompted = $text -match 'NonInteractive mode|Read and Prompt functionality is not available'
    $doneLine = $text -match 'Done\. (Your media stack is ready|Open these in your browser)'
    $vpnLine = $text -match 'You are connected to Mullvad'
    $problems = @([regex]::Matches($text, '(?im)^.*(failed|not running|does not see|could not|cannot be|refusing|^error|not recognized|no file at|were not|was not|is still|timed out).*$') |
        ForEach-Object { $_.Value.Trim() } | Select-Object -Unique -First 12)
    $ok = $doneLine -and $vpnLine -and -not $prompted -and (-not $res -or $res.result -eq 'ok')
    $mins = ''
    $ph = @(Get-Content -LiteralPath (Join-Path $Work 'phases.jsonl') -ErrorAction SilentlyContinue | ForEach-Object { $_ | ConvertFrom-Json } | Where-Object { $_.phase -eq $Label })
    $st = $ph | Where-Object event -EQ 'start' | Select-Object -First 1
    $en = $ph | Where-Object event -EQ 'end' | Select-Object -Last 1
    if ($st -and $en) { $mins = '{0:N1} min' -f ([datetime]$en.time - [datetime]$st.time).TotalMinutes }
    $detail = 'took {0}; final "Done." line: {1}; installer saw Mullvad: {2}; a prompt was reached: {3}; result file: {4}' -f $mins, $doneLine, $vpnLine, $prompted, $(if ($res) { ($res | ConvertTo-Json -Compress) } else { 'none' })
    if ($problems) { $detail += '; problem lines: ' + ($problems -join ' / ') }
    Add-Result $Id (Get-StatusOf $ok) $detail
    $ports = @($Apps | ForEach-Object { Get-Port $_.Setting $_.Port }) + @(Get-Port 'HTTP_PORT' 80)
    if (Get-Setting 'HTTPS_PORT') { $ports += [int](Get-Setting 'HTTPS_PORT') }
    Set-State 'ports' $ports
    $set = foreach ($n in 'DATA_DIR', 'HTTP_PORT', 'JELLYFIN_PORT', 'SONARR_PORT', 'RADARR_PORT', 'PROWLARR_PORT', 'QBITTORRENT_PORT', 'HTTPS_DOMAIN', 'HTTPS_PORT', 'HTTPS_CERTS', 'TZ') { "$n=$(Get-Setting $n)" }
    Add-Result "$Id-SETTINGS" INFO ($set -join ' ')
    $want = ((Get-State)['data_dir'] -replace '/', '\').TrimEnd('\')
    Add-Result "$Id-DATADIR" (Get-StatusOf ((Get-DataDir).TrimEnd('\') -eq $want)) "library folder in .env: $(Get-DataDir)"
    Test-InstalledCommit "$Id-COMMIT"
}

function Test-InstalledCommit([string]$Id) {
    # The installed files must be the tag's files: compare them with the tag on GitHub.
    $tagCommit = Get-TagCommit
    $same = @(); $differ = @()
    foreach ($rel in 'docker-compose.yml', 'caddy/Caddyfile', 'configure/configure.py', 'tests/smoke.py', 'install.ps1', 'uninstall.ps1') {
        $local = Join-Path $Root ($rel -replace '/', '\')
        try {
            $remote = (Invoke-WebRequest -UseBasicParsing -Uri "$(Get-RawBase)/$rel" -TimeoutSec 30).Content -replace "`r`n", "`n"
            $mine = if (Test-Path -LiteralPath $local) { [IO.File]::ReadAllText($local) -replace "`r`n", "`n" } else { '' }
            if ($mine -ceq $remote) { $same += $rel } else { $differ += $rel }
        } catch { $differ += "$rel (download failed)" }
    }
    $marker = Join-Path $Root '.commit'
    $installed = if (Test-Path -LiteralPath $marker) { [IO.File]::ReadAllText($marker).Trim() } else { '' }
    $ok = -not $differ -and (-not $installed -or $installed -eq $tagCommit)
    Set-State 'installed_commit' $(if ($installed) { $installed } else { "files match $tagCommit" })
    Add-Result $Id (Get-StatusOf $ok) ('tag {0} = {1}; .commit in the install folder: {2}; files equal to the tag: {3}; different: {4}' -f (Get-Tag), $tagCommit, $(if ($installed) { $installed } else { 'none' }), ($same -join ', '), $(if ($differ) { $differ -join ', ' } else { 'none' }))
}

function Test-UninstallLog([string]$Label, [string]$Id) {
    $log = Join-Path $Logs "$Label.txt"
    $text = if (Test-Path -LiteralPath $log) { [IO.File]::ReadAllText($log) } else { '' }
    $removed = $text -match 'The media stack is removed'
    $problems = @([regex]::Matches($text, '(?im)^.*(could not|not recognized|^error|refusing|failed|nothing was removed).*$') | ForEach-Object { $_.Value.Trim() } | Select-Object -Unique -First 12)
    Add-Result $Id (Get-StatusOf ($removed -and -not $problems)) ('said "The media stack is removed": {0}; problem lines: {1}' -f $removed, $(if ($problems) { $problems -join ' / ' } else { 'none' }))
}

function New-Sentinel {
    $d = Get-DataDir
    $f = Join-Path $d 'media-stack-test-keep.txt'
    $text = "media-stack test: this file must survive the uninstall. $(Get-Date -Format s)"
    [IO.File]::WriteAllText($f, $text, $Utf8)
    Set-State 'sentinel' $f
    Set-State 'sentinel_text' $text
    Add-Result 'SENTINEL' INFO "wrote $f"
}

function Test-Health([string]$Label, [int]$Wait = 300) {
    $want = [ordered]@{ gluetun = 'healthy'; qbittorrent = 'healthy'; prowlarr = 'healthy'; flaresolverr = 'running'; sonarr = 'healthy'; radarr = 'healthy'; jellyfin = 'healthy'; caddy = 'running'; recyclarr = 'running'; prepare = 'exited0'; configure = 'exited0' }
    $deadline = (Get-Date).AddSeconds([Math]::Min($Wait, 540))
    while ($true) {
        $bad = @()
        $restarts = @()
        $rows = foreach ($svc in $want.Keys) {
            $st = docker inspect --format '{{.State.Status}}|{{if .State.Health}}{{.State.Health.Status}}{{end}}|{{.State.ExitCode}}|{{.RestartCount}}' "media-stack-$svc-1" 2>$null
            if (-not $st) { $st = 'missing|||' }
            $p = "$st".Split('|')
            $ok = switch ($want[$svc]) {
                'healthy' { $p[0] -eq 'running' -and $p[1] -eq 'healthy' }
                'running' { $p[0] -eq 'running' }
                'exited0' { $p[0] -eq 'exited' -and $p[2] -eq '0' }
            }
            if (-not $ok) { $bad += $svc }
            if ($p[3] -and $p[3] -ne '0') { $restarts += "$svc x$($p[3])" }
            '{0,-13} {1,-8} {2,-10} exit={3} restarts={4}' -f $svc, $p[0], $p[1], $p[2], $p[3]
        }
        if (-not $bad -or (Get-Date) -gt $deadline) { break }
        Start-Sleep -Seconds 10
    }
    Write-Log "health-$Label" $rows
    Add-Result "HEALTH-$Label" (Get-StatusOf (-not $bad)) $(if ($bad) { 'not as expected: ' + ($bad -join ', ') } else { 'every service healthy, running or finished as expected' })
    if ($restarts) { Add-Result "HEALTH-$Label-RESTARTS" WARN ('containers restarted by Docker: ' + ($restarts -join ', ')) }
}

function Test-Vpn([string]$Label, [string[]]$Which = @('gluetun', 'qbittorrent', 'prowlarr', 'flaresolverr')) {
    foreach ($svc in $Which) {
        $v = Get-MullvadView $svc
        Add-Result "VPN-$Label-$svc" (Get-StatusOf $v.Mullvad) $v.Text
    }
}

function Test-KillSwitch {
    $q = 'media-stack-qbittorrent-1'
    $ifs = (Invoke-Native { docker exec $q ls /sys/class/net }).Lines -join ' '
    $toNet = Invoke-Native { docker exec $q curl -sS -m 10 --interface eth0 -o /dev/null -w '%{http_code}' https://1.1.1.1/ }
    $toStack = Invoke-Native { docker exec $q curl -sS -m 10 --interface eth0 -o /dev/null -w '%{http_code}' http://172.30.0.3:8989/ping }
    $ok = $ifs -match 'eth0' -and $toNet.Code -ne 0 -and $toStack.Text -match '200'
    Add-Result 'KILL-FIREWALL' (Get-StatusOf $ok) ('interfaces: {0}; internet through eth0: curl exit {1}; Sonarr through eth0 (control, must work): {2}' -f $ifs, $toNet.Code, $toStack.Text)
    $v6 = Invoke-Native { docker exec $q curl -6 -sS -m 10 -o /dev/null https://ipv6.am.i.mullvad.net/ }
    Add-Result 'KILL-IPV6' (Get-StatusOf ($v6.Code -ne 0)) "IPv6 from qBittorrent: curl exit $($v6.Code) (anything but 0 is a pass)"

    Set-Phase 'kill-stop' start | Out-Null
    docker stop media-stack-gluetun-1 | Out-Null
    Start-Sleep -Seconds 5
    $qState = (docker inspect --format '{{.State.Status}}' $q 2>$null) -join ''
    $ifs2 = (Invoke-Native { docker exec $q ls /sys/class/net }).Lines -join ' '
    $https = Invoke-Native { docker exec $q curl -sS -m 10 https://am.i.mullvad.net/ip }
    $plain = Invoke-Native { docker exec $q curl -sS -m 10 -o /dev/null -w '%{http_code}' http://1.1.1.1/ }
    $ok = $https.Code -ne 0 -and $plain.Code -ne 0
    Add-Result 'KILL-STOP' (Get-StatusOf $ok) ('VPN container stopped; qBittorrent {0}, interfaces: {1}; HTTPS by name: curl exit {2}; plain IP: curl exit {3}' -f $qState, $ifs2, $https.Code, $plain.Code)

    docker start media-stack-gluetun-1 | Out-Null
    $t0 = Get-Date
    do { Start-Sleep -Seconds 5; $h = (docker inspect --format '{{if .State.Health}}{{.State.Health.Status}}{{end}}' media-stack-gluetun-1 2>$null) -join '' } while ($h -ne 'healthy' -and ((Get-Date) - $t0).TotalSeconds -lt 180)
    $secs = [int]((Get-Date) - $t0).TotalSeconds
    # The panel looks for stranded apps about once a minute and recreates them.
    $t1 = Get-Date
    do {
        Start-Sleep -Seconds 45
        $v = Get-MullvadView 'qbittorrent'
        $p = Get-MullvadView 'prowlarr'
        $f = Get-MullvadView 'flaresolverr'
        $self = $v.Mullvad -and $p.Mullvad -and $f.Mullvad
    } while (-not $self -and ((Get-Date) - $t1).TotalSeconds -lt 210)
    $back = [int]((Get-Date) - $t1).TotalSeconds
    Set-Phase 'kill-stop' end | Out-Null
    Add-Result 'KILL-SELF-RECOVER' (Get-StatusOf $self 'WARN') ('VPN container {0} after {1} s; {5} s later qBittorrent: {2}; Prowlarr: {3}; FlareSolverr: {4}' -f $h, $secs, $v.Text, $p.Text, $f.Text, $back)
    if ($self) { Add-Result 'KILL-RECOVER' PASS 'not needed: the apps behind the VPN came back by themselves' }
    else { '== The apps behind the VPN did not come back. Apply the documented recovery (TESTING.md 6.3), then: mst vpn-apps KILL-RECOVER' }
}

function Test-VpnApps([string]$Id) {
    $v = Get-MullvadView 'qbittorrent'
    $p = Get-MullvadView 'prowlarr'
    $f = Get-MullvadView 'flaresolverr'
    Add-Result $Id (Get-StatusOf ($v.Mullvad -and $p.Mullvad -and $f.Mullvad)) ('qBittorrent: {0}; Prowlarr: {1}; FlareSolverr: {2}' -f $v.Text, $p.Text, $f.Text)
}

function Test-PortsBound([string]$Label) {
    # Every port in .env is held (by Docker for Caddy) and none sits in a range Windows reserved,
    # which Hyper-V and WSL can change at every boot.
    $ports = @($Apps | ForEach-Object { Get-Port $_.Setting $_.Port }) + @(Get-Port 'HTTP_PORT' 80)
    if (Get-Setting 'HTTPS_DOMAIN') { $ports += Get-Port 'HTTPS_PORT' 443 }
    $ranges = foreach ($l in (netsh int ipv4 show excludedportrange protocol=tcp)) { if ($l -match '^\s*(\d+)\s+(\d+)') { , @([int]$Matches[1], [int]$Matches[2]) } }
    $free = @($ports | Where-Object { (Get-Listener $_).Count -eq 0 })
    $reserved = @(foreach ($p in $ports) { foreach ($r in $ranges) { if ($p -ge $r[0] -and $p -le $r[1]) { "$p (in $($r[0])-$($r[1]))" } } })
    $published = (@(docker ps --filter name=media-stack-caddy-1 --format '{{.Ports}}') -join ' ')
    Add-Result "PORTS-$Label" (Get-StatusOf (-not $free -and -not $reserved)) ('ports {0}; not listening: {1}; inside a Windows-reserved range: {2}; Caddy publishes: {3}' -f ($ports -join ','), $(if ($free) { $free -join ',' } else { 'none' }), $(if ($reserved) { $reserved -join ', ' } else { 'none' }), $published)
}

function Test-QbitGuard {
    $q = Invoke-RestMethod -Uri "http://localhost:$(Get-Port 'QBITTORRENT_PORT' 8080)/api/v2/app/preferences" -TimeoutSec 30
    $list = @("$($q.excluded_file_names)" -split '[\r\n|]+' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    $ok = [bool]$q.excluded_file_names_enabled -and $list -contains '*.exe' -and $list -contains '*.lnk'
    Add-Result 'QBIT-EXCLUDED' (Get-StatusOf $ok) ('excluded file names on: {0}; list: {1}' -f $q.excluded_file_names_enabled, ($list -join ' '))
}

function Test-ViewerAccount {
    $users = @(Invoke-Jellyfin '/Users')
    $tv = @($users | Where-Object { $_.Name -eq 'tv' })[0]
    $ok = $tv -and -not $tv.Policy.IsAdministrator -and -not $tv.Policy.IsDisabled
    Add-Result 'JELLYFIN-TV-USER' (Get-StatusOf $ok) $(if ($tv) { 'user tv exists; administrator: {0}; disabled: {1}; has a password: {2}; users: {3}' -f $tv.Policy.IsAdministrator, $tv.Policy.IsDisabled, $tv.HasPassword, (($users | ForEach-Object { $_.Name }) -join ', ') } else { 'no Jellyfin user named tv; users: ' + (($users | ForEach-Object { $_.Name }) -join ', ') })
}

function Test-Indexer {
    $ix = @(Invoke-Arr prowlarr GET 'indexer')
    $st = @(Invoke-Arr prowlarr GET 'indexerstatus')
    $rows = foreach ($i in $ix) {
        $fail = @($st | Where-Object { $_.indexerId -eq $i.id })[0]
        '{0}: enabled={1}{2}' -f $i.name, $i.enable, $(if ($fail) { ", failing since $($fail.initialFailure)" } else { '' })
    }
    Add-Result 'INDEXERS' INFO ($rows -join '; ')
}

function Test-TimeZone {
    $tz = Get-Setting 'TZ'
    $iana = $null
    $method = [TimeZoneInfo].GetMethod('TryConvertWindowsIdToIanaId', [Type[]]@([string], [string].MakeByRefType()))
    if ($method) { [void][TimeZoneInfo]::TryConvertWindowsIdToIanaId([TimeZoneInfo]::Local.Id, [ref]$iana) }
    $inside = ((docker exec media-stack-sonarr-1 date +%z 2>$null) -join '').Trim()
    $offset = (Get-Date).ToString('zzz') -replace ':', ''
    Add-Result 'TZ' INFO ('.env TZ={0}; Windows {1} (IANA {2}); offset inside Sonarr {3}, on Windows {4}; same: {5}' -f $tz, [TimeZoneInfo]::Local.Id, $iana, $inside, $offset, ($inside -eq $offset))
}

function Test-DnsLeak([string]$Label) {
    $hostOrg = $null
    try { $j = Invoke-RestMethod -Uri 'https://am.i.mullvad.net/json' -TimeoutSec 15; if (-not $j.mullvad_exit_ip) { $hostOrg = $j.organization } } catch { $null = $_ }
    foreach ($svc in 'qbittorrent', 'gluetun') {
        $c = "media-stack-$svc-1"
        $id = [guid]::NewGuid().ToString()
        if ($svc -eq 'gluetun') {
            docker exec $c wget -q -O /dev/null -T 15 "https://$id.dnsleak.am.i.mullvad.net/" 2>$null | Out-Null
            Start-Sleep -Seconds 3
            $raw = docker exec $c wget -qO- -T 15 "https://am.i.mullvad.net/dnsleak/$id" 2>$null
        } else {
            docker exec $c curl -s -m 15 -o /dev/null "https://$id.dnsleak.am.i.mullvad.net/" 2>$null | Out-Null
            Start-Sleep -Seconds 3
            $raw = docker exec $c curl -sS -m 15 "https://am.i.mullvad.net/dnsleak/$id" 2>$null
        }
        $parsed = $null
        try { $parsed = ConvertFrom-Json -InputObject ("$raw") } catch { $null = $_ }
        $list = @(foreach ($x in $parsed) { if ($x) { $x } })
        $orgs = @($list | ForEach-Object { $_.organization } | Select-Object -Unique)
        $mull = @($list | Where-Object { $_.mullvad_dns }).Count
        $isp = $hostOrg -and ($orgs -contains $hostOrg)
        $status = if (-not $list.Count) { 'WARN' } elseif ($isp) { 'FAIL' } elseif ($mull -eq $list.Count) { 'PASS' } else { 'WARN' }
        $detail = '{0} resolver(s) seen, {1} of them Mullvad DNS; organisations: {2}; same organisation as this computer''s own connection: {3}' -f $list.Count, $mull, ($orgs -join ', '), [bool]$isp
        Add-Result "DNS-$Label-$svc" $status $detail
    }
}

function Test-Caddy([string]$Label) {
    $httpPort = Get-Port 'HTTP_PORT' 80
    $lan = Get-LanIp
    if ($lan) { Set-State 'lan_ip' $lan }
    $rows = @()
    $fails = @()
    foreach ($a in $Apps) {
        $port = Get-Port $a.Setting $a.Port
        $c1 = Get-Code "http://localhost:$port/"
        $url = if ($httpPort -eq 80) { "http://$($a.Name).localhost/" } else { "http://$($a.Name).localhost:$httpPort/" }
        $c2 = Get-Code $url @('--resolve', "$($a.Name).localhost:${httpPort}:127.0.0.1")
        if ($a.Name -eq 'jellyfin') {
            $other = ((& curl.exe -s -m 10 -H 'Host: sonarr.localhost' "http://127.0.0.1:$port/health") -join '')
            $hostOk = $other -eq 'Healthy'
            $listenOk = @(Get-Listener $port | Where-Object { $_ -in '0.0.0.0', '::' }).Count -gt 0
            $lanCode = if ($lan) { Get-Code "http://${lan}:$port/" } else { 'no LAN address' }
            $lanOk = -not $lan -or (Test-Answered $lanCode)
        } else {
            $other = Get-Code "http://127.0.0.1:$port/" @('-H', 'Host: rebind.example')
            $hostOk = $other -eq '403'
            $listenOk = Test-LoopbackOnly $port
            $lanCode = if ($lan) { Get-Code "http://${lan}:$port/" } else { 'no LAN address' }
            $lanOk = -not $lan -or (Test-Refused $lanCode)
        }
        $ok = (Test-Answered $c1) -and (Test-Answered $c2) -and $hostOk -and $listenOk -and $lanOk
        if (-not $ok) { $fails += $a.Name }
        $rows += '{0,-12} localhost:{1}={2}  {3}={4}  other Host header={5}  listens on {6}  from LAN IP={7}' -f $a.Name, $port, $c1, $url, $c2, $other, ((Get-Listener $port) -join ','), $lanCode
        Add-Result "CADDY-$Label-$($a.Name)" (Get-StatusOf $ok) $rows[-1]
    }
    $body = Join-Path $Work 'caddy-body.tmp'
    $code = & curl.exe -s -m 10 -o $body -w '%{http_code}' -H 'Host: rebind.example' "http://127.0.0.1:$httpPort/" 2>$null
    $len = if (Test-Path -LiteralPath $body) { (Get-Item -LiteralPath $body).Length } else { 0 }
    $leak = (Test-Path -LiteralPath $body) -and ([IO.File]::ReadAllText($body) -match 'Sonarr|Radarr|Prowlarr|qBittorrent|Jellyfin')
    Remove-Item -LiteralPath $body -ErrorAction SilentlyContinue
    Add-Result "CADDY-$Label-PORT80-OTHERHOST" (Get-StatusOf (-not $leak -and ($len -eq 0 -or "$code" -match '^4'))) "port $httpPort with Host rebind.example: HTTP $code, $len bytes, app page: $leak"
    Add-Result "CADDY-$Label-PORT80-LISTEN" (Get-StatusOf (Test-LoopbackOnly $httpPort)) "port $httpPort listens on $((Get-Listener $httpPort) -join ',')"
    $published = @(docker ps --filter $Project --format '{{.Names}} {{.Ports}}' | Where-Object { $_ -match '->' })
    $others = @($published | Where-Object { $_ -notmatch '^media-stack-caddy-1 ' })
    Add-Result "CADDY-$Label-ONLYDOOR" (Get-StatusOf (-not $others)) $(if ($others) { 'other containers publish ports: ' + ($others -join '; ') } else { 'only Caddy publishes ports' })
    Write-Log "caddy-$Label" $rows | Out-Null
}

function Test-Bind {
    $c = 'media-stack-radarr-1'
    $data = Get-DataDir
    $w = Invoke-Native { docker exec $c sh -c 'echo ok > /data/media/movies/.mst-write && cat /data/media/movies/.mst-write && rm /data/media/movies/.mst-write' }
    Add-Result 'BIND-WRITE' (Get-StatusOf ($w.Code -eq 0 -and $w.Text -match 'ok')) "Radarr writes into the library over the bind mount: exit $($w.Code)"
    $l = Invoke-Native { docker exec $c sh -c 'echo x > /data/torrents/.mst-a && ln /data/torrents/.mst-a /data/media/movies/.mst-b && stat -c %h:%i /data/torrents/.mst-a /data/media/movies/.mst-b' }
    $win = Join-Path $data 'torrents\.mst-a'
    $fs = Invoke-Native { fsutil hardlink list $win }
    $lt = (Get-Item -LiteralPath $win -Force -ErrorAction SilentlyContinue).LinkType
    docker exec $c rm -f /data/torrents/.mst-a /data/media/movies/.mst-b 2>$null | Out-Null
    $stat = @($l.Lines | Where-Object { $_ -match '^\d+:\d+$' })
    $linux = $l.Code -eq 0 -and $stat.Count -eq 2 -and $stat[0].Split(':')[0] -eq '2' -and $stat[0].Split(':')[1] -eq $stat[1].Split(':')[1]
    $names = @($fs.Lines | Where-Object { $_ -match '^\\' })
    $windows = $names.Count -ge 2 -or $lt -eq 'HardLink'
    $status = if ($linux -and $windows) { 'PASS' } else { 'WARN' }
    Add-Result 'BIND-HARDLINK' $status ('ln inside the container: exit {0}, links:inode {1}; Windows sees {2} name(s) (fsutil exit {3}), LinkType {4}' -f $l.Code, ($stat -join ' '), $names.Count, $fs.Code, $lt)
}

function Test-Smoke([string]$Label) {
    Push-Location -LiteralPath $Root
    $r = Invoke-Native { docker compose run --rm -v "$Root\tests:/tests:ro" --entrypoint python3 configure /tests/smoke.py }
    Pop-Location
    Write-Log "smoke-$Label" $r.Lines | Out-Null
    $failed = @($r.Lines | Where-Object { $_ -match '^FAIL' })
    $okCount = @($r.Lines | Where-Object { $_ -match '^ok ' }).Count
    Add-Result "SMOKE-$Label" (Get-StatusOf ($r.Code -eq 0)) ('exit {0}; {1} ok; failed: {2}' -f $r.Code, $okCount, $(if ($failed) { $failed -join ' / ' } else { 'none' }))
}

function Get-Resource([string]$Label) {
    $st = Invoke-Native { docker stats --no-stream --format '{{.Name}} cpu={{.CPUPerc}} mem={{.MemUsage}}' }
    $vm = @(Get-Process -Name vmmemWSL, vmmem -ErrorAction SilentlyContinue | ForEach-Object { '{0} {1:N0} MB' -f $_.Name, ($_.WorkingSet64 / 1MB) })
    Write-Log "resources-$Label" (@($st.Lines) + $vm) | Out-Null
    $free = New-Object IO.DriveInfo $env:SystemDrive
    Add-Result "RESOURCES-$Label" INFO ('WSL VM: {0}; {1} free on {2}; per container in logs\resources-{3}.txt' -f $(if ($vm) { $vm -join ', ' } else { 'not readable' }), ('{0:N1} GB' -f ($free.AvailableFreeSpace / 1GB)), $env:SystemDrive, $Label)
}

function Save-Snapshot([string]$Label) {
    $snap = [ordered]@{}
    $files = [ordered]@{}
    foreach ($rel in '.env', 'gluetun\wireguard\wg0.conf', 'docker-compose.yml', 'caddy\Caddyfile', 'configure\configure.py') {
        $p = Join-Path $Root $rel
        $files[$rel] = if (Test-Path -LiteralPath $p) { (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash.Substring(0, 16) } else { 'missing' }
    }
    $files['hosts'] = (Get-FileHash -LiteralPath $HostsPath -Algorithm SHA256).Hash.Substring(0, 16)
    $snap.files = $files
    $snap.envkeys = @([IO.File]::ReadAllLines((Join-Path $Root '.env')) | ForEach-Object { if ($_ -match '^\s*([A-Z_]+)=') { $Matches[1] } } | Sort-Object)
    $snap.containers = @(docker ps -a --filter $Project --format '{{.Names}} {{.ID}}' | Sort-Object)
    $snap.volumes = @(docker volume ls -q --filter $Project | Sort-Object)
    $snap.networks = @(docker network ls --filter $Project --format '{{.Name}} {{.ID}}' | Sort-Object)
    try {
        $snap.prowlarr = [ordered]@{
            indexers        = @(Invoke-Arr prowlarr GET 'indexer' | ForEach-Object { "$($_.definitionName) enabled=$($_.enable)" } | Sort-Object)
            applications    = @(Invoke-Arr prowlarr GET 'applications' | ForEach-Object { $_.name } | Sort-Object)
            downloadclients = @(Invoke-Arr prowlarr GET 'downloadclient' | ForEach-Object { $_.name } | Sort-Object)
            proxies         = @(Invoke-Arr prowlarr GET 'indexerproxy' | ForEach-Object { $_.name } | Sort-Object)
            tags            = @(Invoke-Arr prowlarr GET 'tag' | ForEach-Object { $_.label } | Sort-Object)
        }
    } catch { $snap.prowlarr = "error: $($_.Exception.Message)" }
    foreach ($app in 'sonarr', 'radarr') {
        try {
            $snap[$app] = [ordered]@{
                rootfolders     = @(Invoke-Arr $app GET 'rootfolder' | ForEach-Object { $_.path } | Sort-Object)
                downloadclients = @(Invoke-Arr $app GET 'downloadclient' | ForEach-Object { $_.name } | Sort-Object)
                notifications   = @(Invoke-Arr $app GET 'notification' | ForEach-Object { $_.name } | Sort-Object)
                qualityprofiles = @(Invoke-Arr $app GET 'qualityprofile' | ForEach-Object { $_.name } | Sort-Object)
                indexers        = @(Invoke-Arr $app GET 'indexer').Count
                hardlinks       = (Invoke-Arr $app GET 'config/mediamanagement').copyUsingHardlinks
            }
        } catch { $snap[$app] = "error: $($_.Exception.Message)" }
    }
    try { $snap.jellyfin = @(Invoke-Jellyfin '/Library/VirtualFolders' | ForEach-Object { "$($_.Name)=$($_.Locations -join ',')" } | Sort-Object) } catch { $snap.jellyfin = "error: $($_.Exception.Message)" }
    try {
        $q = Invoke-RestMethod -Uri "http://localhost:$(Get-Port 'QBITTORRENT_PORT' 8080)/api/v2/app/preferences" -TimeoutSec 30
        $snap.qbittorrent = 'save_path={0} interface={1} max_active_downloads={2} queueing={3}' -f $q.save_path, $q.current_network_interface, $q.max_active_downloads, $q.queueing_enabled
    } catch { $snap.qbittorrent = "error: $($_.Exception.Message)" }
    $snap.trusted = @(Get-ChildItem Cert:\CurrentUser\Root | Where-Object { $_.Subject -match 'media-stack' } | ForEach-Object { $_.Thumbprint } | Sort-Object)
    $run = Get-ItemProperty -LiteralPath $RunKey -ErrorAction SilentlyContinue
    $snap.runkey = if ($run -and $run.PSObject.Properties.Name -contains 'MediaStackPanel') { 'present' } else { 'absent' }
    [IO.File]::WriteAllText((Join-Path $Work "snapshot-$Label.json"), (Protect-Text ($snap | ConvertTo-Json -Depth 6)), $Utf8)
    "snapshot $Label saved: $(@($snap.containers).Count) containers, $(@($snap.volumes).Count) volumes"
}

function Compare-Snapshot([string]$A, [string]$B, [string]$RunLabel) {
    $x = [IO.File]::ReadAllText((Join-Path $Work "snapshot-$A.json")) | ConvertFrom-Json
    $y = [IO.File]::ReadAllText((Join-Path $Work "snapshot-$B.json")) | ConvertFrom-Json
    $diff = @()
    foreach ($p in $x.PSObject.Properties.Name) {
        $u = $x.$p | ConvertTo-Json -Depth 6 -Compress
        $v = $y.$p | ConvertTo-Json -Depth 6 -Compress
        if ($u -ne $v) { $diff += $p; Write-Log 'idempotency-diff' @("$p before: $u", "$p after:  $v") | Out-Null }
    }
    $s = Get-State
    $mins = [int]((Get-Date) - [datetime]$s["$RunLabel-start"]).TotalMinutes + 1
    $conf = Invoke-Native { docker logs --since "$($mins)m" media-stack-configure-1 }
    Write-Log 'idempotency-configure' $conf.Lines | Out-Null
    $cfgOk = $conf.Text -match 'indexers present' -and $conf.Text -notmatch 'added library|first-run setup|added indexers'
    $detail = 'changed: {0}; second setup run said "indexers present" and added nothing: {1}' -f $(if ($diff) { $diff -join ', ' } else { 'nothing' }), $cfgOk
    Add-Result 'IDEMPOTENT' (Get-StatusOf (-not $diff -and $cfgOk)) $detail
}

function Find-PanelSource {
    $p = Join-Path $Root 'panel\panel.ps1'
    if (-not (Test-Path -LiteralPath $p)) { return Add-Result 'PANEL' SKIP 'panel\panel.ps1 is not in this install' }
    $lines = [IO.File]::ReadAllLines($p)
    $hits = for ($i = 0; $i -lt $lines.Count; $i++) {
        if ($lines[$i] -match '/api/|Origin|Host|[Tt]oken|Prefixes|HttpListener|Referer|Sec-Fetch|Cookie|X-[A-Za-z-]+') { '{0,5}: {1}' -f ($i + 1), $lines[$i].Trim() }
    }
    Write-Log 'panel-source' $hits | Out-Null
    Add-Result 'PANEL-PRESENT' INFO ('panel.ps1 has {0} lines; route and header lines in logs\panel-source.txt' -f $lines.Count)
}

function Test-PanelApi([string]$TokenHeader, [string]$ReadPath, [string]$PostPath) {
    # $TokenHeader is a header line with {0} for the token, e.g. "X-Panel-Token: {0}".
    $port = Get-PanelPort
    $base = "http://127.0.0.1:$port"
    $tokFile = Join-Path $env:LOCALAPPDATA 'media-stack\panel-token'
    $tok = if (Test-Path -LiteralPath $tokFile) { [IO.File]::ReadAllText($tokFile).Trim() } else { '' }
    Add-Result 'PANEL-TOKENFILE' (Get-StatusOf ($tok -match '^[0-9a-f]{64}$')) 'the token file holds a 64-hex-digit token (value not shown)'
    $h = $TokenHeader -f $tok
    $bad = $TokenHeader -f ('0' * 64)
    $hello = ((& curl.exe -s -m 10 "$base/api/hello") -join '')
    Add-Result 'PANEL-HELLO' (Get-StatusOf ($hello -match 'media-stack-panel')) 'GET /api/hello answers media-stack-panel'
    # A body the POST route accepts (the update check), so the allowed control can answer 2xx. In a
    # file: Windows PowerShell drops the double quotes of a JSON argument to curl.exe.
    $postBody = Join-Path $Work 'panel-post.json'
    [IO.File]::WriteAllText($postBody, '{"name":"version"}')
    $c = [ordered]@{
        'no token'                 = Get-Code "$base$ReadPath"
        'wrong token'              = Get-Code "$base$ReadPath" @('-H', $bad)
        'right token'              = Get-Code "$base$ReadPath" @('-H', $h)
        'right token, other Host'  = Get-Code "$base$ReadPath" @('-H', $h, '-H', "Host: evil.example:$port")
        'POST, evil Origin'        = Get-Code "$base$PostPath" @('-X', 'POST', '-H', $h, '-H', 'Origin: http://evil.example', '-H', 'Content-Type: application/json', '-d', "@$postBody")
        'POST, Origin null'        = Get-Code "$base$PostPath" @('-X', 'POST', '-H', $h, '-H', 'Origin: null', '-H', 'Content-Type: application/json', '-d', "@$postBody")
        'POST, own Origin'         = Get-Code "$base$PostPath" @('-X', 'POST', '-H', $h, '-H', "Origin: http://localhost:$port", '-H', 'Content-Type: application/json', '-d', "@$postBody")
        'POST, no Origin'          = Get-Code "$base$PostPath" @('-X', 'POST', '-H', $h, '-H', 'Content-Type: application/json', '-d', "@$postBody")
        'simple POST, no token'    = Get-Code "$base$PostPath" @('-X', 'POST', '-H', 'Origin: http://evil.example', '-H', 'Content-Type: text/plain', '-d', 'x')
    }
    $line = ($c.Keys | ForEach-Object { "$_=$($c[$_])" }) -join '; '
    Write-Log 'panel-api' $line | Out-Null
    $allowedOk = (Test-Answered $c['right token']) -and (Test-Answered $c['POST, own Origin'])
    Add-Result 'PANEL-TOKEN' (Get-StatusOf (Test-Answered $c['right token'])) "with the token: $($c['right token'])"
    $verified = if ($allowedOk) { 'FAIL' } else { 'WARN' }
    Add-Result 'PANEL-NOTOKEN' $(if ((Test-Refused $c['no token']) -and (Test-Refused $c['wrong token'])) { 'PASS' } else { $verified }) "no token: $($c['no token']); wrong token: $($c['wrong token'])"
    Add-Result 'PANEL-HOST' $(if (Test-Refused $c['right token, other Host']) { 'PASS' } else { $verified }) "Host evil.example: $($c['right token, other Host'])"
    $originOk = (Test-Refused $c['POST, evil Origin']) -and (Test-Refused $c['POST, Origin null'])
    Add-Result 'PANEL-ORIGIN' $(if ($originOk -and $allowedOk) { 'PASS' } elseif ($originOk) { 'WARN' } else { 'FAIL' }) ('evil Origin: {0}; Origin null: {1}; own Origin (control, must be 2xx): {2}' -f $c['POST, evil Origin'], $c['POST, Origin null'], $c['POST, own Origin'])
    Add-Result 'PANEL-CSRF' (Get-StatusOf (Test-Refused $c['simple POST, no token'])) "text/plain POST from evil.example without a token: $($c['simple POST, no token'])"
    Add-Result 'PANEL-NO-ORIGIN' INFO "POST with the token and no Origin: $($c['POST, no Origin'])"
    Add-Result 'PANEL-LISTEN' (Get-StatusOf (Test-LoopbackOnly $port)) "port $port listens on $((Get-Listener $port) -join ',')"
    $lan = (Get-State)['lan_ip']
    if ($lan) { $lc = Get-Code "http://${lan}:$port/api/hello"; Add-Result 'PANEL-LAN' (Get-StatusOf (Test-Refused $lc)) "from this computer's LAN address: $lc" }
}

function Test-PanelRegistration([string]$Id) {
    $run = (Get-ItemProperty -LiteralPath $RunKey -ErrorAction SilentlyContinue).MediaStackPanel
    $links = foreach ($f in [Environment]::GetFolderPath('Programs'), [Environment]::GetFolderPath('Desktop')) { $p = Join-Path $f 'Media Stack.lnk'; '{0}={1}' -f $p, (Test-Path -LiteralPath $p) }
    $procs = @(Get-CimInstance Win32_Process -Filter "Name = 'powershell.exe'" | Where-Object { $_.CommandLine -match 'panel\\panel\.ps1' })
    $runOk = "$run" -match 'panel\\panel\.ps1' -and "$run" -match '-Logon'
    $linksOk = @($links | Where-Object { $_ -match '=False$' }).Count -eq 0
    Add-Result $Id (Get-StatusOf ($runOk -and $linksOk)) ('Run key: {0}; shortcuts: {1}' -f $(if ($run) { $run } else { 'missing' }), ($links -join '; '))
    $pc = $procs.Count
    Add-Result "$Id-PROCESSES" $(if ($pc -eq 1) { 'PASS' } elseif ($pc -eq 0) { 'FAIL' } else { 'WARN' }) ('{0} panel process(es): {1}' -f $pc, (($procs | ForEach-Object { $_.CommandLine -replace '^.*panel\.ps1"?', 'panel.ps1' }) -join ' | '))
}

function Test-Bundle([string]$Path, [string]$Id) {
    $tmp = Join-Path $env:TEMP ('mst-bundle-' + [guid]::NewGuid())
    New-Item -ItemType Directory -Force -Path $tmp | Out-Null
    if ($Path -like '*.zip') { Expand-Archive -LiteralPath $Path -DestinationPath $tmp } else { Copy-Item -LiteralPath $Path -Destination $tmp }
    foreach ($z in @(Get-ChildItem -LiteralPath $tmp -Recurse -Filter *.zip)) { Expand-Archive -LiteralPath $z.FullName -DestinationPath (Join-Path $z.DirectoryName ($z.BaseName + '-unzipped')); Remove-Item -LiteralPath $z.FullName }
    $count = @(Get-ChildItem -LiteralPath $tmp -Recurse -File).Count
    $hits = @(Find-Secret $tmp)
    if (-not $hits) {
        $dest = Join-Path $Logs 'panel-bundle'
        New-Item -ItemType Directory -Force -Path $dest | Out-Null
        foreach ($f in Get-ChildItem -LiteralPath $tmp -Recurse -File) { [IO.File]::WriteAllText((Join-Path $dest $f.Name), (Protect-Text ([IO.File]::ReadAllText($f.FullName))), $Utf8) }
    }
    Remove-Item -LiteralPath $tmp -Recurse -Force
    Add-Result $Id (Get-StatusOf (-not $hits)) ('{0} file(s); secret-like findings: {1}' -f $count, $(if ($hits) { $hits -join ' / ' } else { 'none' }))
}

function Invoke-E2EAdd([string]$TmdbId = '10378') {
    $existing = @(Invoke-Arr radarr GET "movie?tmdbId=$TmdbId")
    if ($existing.Count -gt 0) { $movie = $existing[0] } else {
        $look = Invoke-Arr radarr GET "movie/lookup/tmdb?tmdbId=$TmdbId" | Select-Object -First 1
        $qps = @(Invoke-Arr radarr GET 'qualityprofile')
        $qp = @(@($qps | Where-Object { $_.name -eq 'Any' }) + @($qps | Where-Object { $_.name -eq 'HD Bluray + WEB' }) + $qps)[0]
        $extra = @{ qualityProfileId = $qp.id; rootFolderPath = '/data/media/movies'; monitored = $true; minimumAvailability = 'released'; addOptions = @{ searchForMovie = $false } }
        foreach ($k in $extra.Keys) { $look | Add-Member -NotePropertyName $k -NotePropertyValue $extra[$k] -Force }
        $movie = Invoke-Arr radarr POST 'movie' $look | Select-Object -First 1
    }
    $data = Get-DataDir
    Set-State 'e2e_movie_id' $movie.id
    Set-State 'e2e_title' ('{0} ({1})' -f $movie.title, $movie.year)
    Set-State 'e2e_before' @(Get-ChildItem -LiteralPath (Join-Path $data 'torrents'), (Join-Path $data 'media\movies') -Force -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName })
    $rel = @(Invoke-Arr radarr GET "release?movieId=$($movie.id)")
    $cand = @($rel | Where-Object { $_.protocol -eq 'torrent' -and $_.seeders -ge 3 -and $_.size -gt 100MB -and $_.size -le 4GB -and $_.title -notmatch '(?i)\.(exe|scr|bat|cmd|zip|rar|iso)$|password|keygen|crack' } |
        Sort-Object @{ Expression = { [bool]$_.rejected } }, @{ Expression = { $_.size } } | Select-Object -First 8)
    $list = @(for ($i = 0; $i -lt $cand.Count; $i++) {
        $x = $cand[$i]
        [pscustomobject]@{ n = $i + 1; gb = [math]::Round($x.size / 1GB, 2); seeders = $x.seeders; indexer = $x.indexer; quality = $x.quality.quality.name; title = $x.title; rejected = ((@($x.rejections) | Select-Object -First 2) -join '; '); guid = $x.guid; indexerId = $x.indexerId }
    })
    [IO.File]::WriteAllText((Join-Path $Work 'e2e-candidates.json'), (ConvertTo-Json -InputObject $list -Depth 4), $Utf8)
    Add-Result 'E2E-SEARCH' (Get-StatusOf ($cand.Count -gt 0)) ('{0} ({1}): {2} releases found, {3} usable (torrent, 3+ seeders, 0.1-4 GB)' -f $movie.title, $movie.year, $rel.Count, $cand.Count)
    $list | Format-Table n, gb, seeders, indexer, quality, title, rejected -AutoSize | Out-String -Width 260
}

function Invoke-E2EGrab([int]$N) {
    $all = @(foreach ($x in ([IO.File]::ReadAllText((Join-Path $Work 'e2e-candidates.json')) | ConvertFrom-Json)) { $x })
    $c = @($all | Where-Object { $_.n -eq $N })[0]
    if (-not $c) { throw "There is no candidate $N" }
    Invoke-Arr radarr POST 'release' @{ guid = $c.guid; indexerId = [int]$c.indexerId } | Out-Null
    Set-State 'e2e_grab' (Get-Date).ToString('o')
    Set-State 'e2e_last_progress' 0
    Set-State 'e2e_last_progress_at' (Get-Date).ToString('o')
    Set-Phase 'e2e-download' start | Out-Null
    Add-Result 'E2E-GRAB' PASS ('sent to qBittorrent: {0} ({1} GB, {2} seeders, {3})' -f $c.title, $c.gb, $c.seeders, $c.indexer)
}

function Invoke-E2EWait([int]$Wait = 90) {
    $s = Get-State
    $id = $s['e2e_movie_id']
    $lastP = [double]$s['e2e_last_progress']
    $deadline = (Get-Date).AddSeconds([Math]::Min($Wait, 540))
    $m = $null
    do {
        $t = @(Get-QbTorrent)
        $m = Invoke-Arr radarr GET "movie/$id" | Select-Object -First 1
        $q = @(Invoke-Arr radarr GET "queue/details?movieId=$id")
        $tl = foreach ($x in $t) { '{0:P0} {1} {2:N1} MB/s seeds {3}: {4}' -f $x.progress, $x.state, ($x.dlspeed / 1MB), $x.num_seeds, $x.name }
        $ql = foreach ($x in $q) { 'queue {0}/{1} {2}' -f $x.status, $x.trackedDownloadState, ((@($x.statusMessages) | ForEach-Object { $_.messages }) -join ' ') }
        '{0:HH:mm:ss} {1} | {2} | imported={3}' -f (Get-Date), ($tl -join ' / '), ($ql -join ' / '), $m.hasFile
        if ($t.Count -and [double]$t[0].progress -gt $lastP) {
            $lastP = [double]$t[0].progress
            Set-State 'e2e_last_progress' $lastP
            Set-State 'e2e_last_progress_at' (Get-Date).ToString('o')
            if ($lastP -ge 1 -and -not (Get-State)['e2e_downloaded']) { Set-State 'e2e_downloaded' (Get-Date).ToString('o') }
        }
        if ($m.hasFile) { break }
        Start-Sleep -Seconds 20
    } while ((Get-Date) -lt $deadline)
    $s = Get-State
    if ($m.hasFile) {
        Set-Phase 'e2e-download' end | Out-Null
        $grab = [datetime]$s['e2e_grab']
        $dl = if ($s['e2e_downloaded']) { [datetime]$s['e2e_downloaded'] } else { Get-Date }
        Add-Result 'E2E-DOWNLOAD' PASS ('downloaded in {0:N1} min' -f ($dl - $grab).TotalMinutes)
        Add-Result 'E2E-IMPORT' PASS ('Radarr imported it {0:N1} min after the download finished' -f ((Get-Date) - $dl).TotalMinutes)
    } else {
        $since = ((Get-Date) - [datetime]$s['e2e_last_progress_at']).TotalMinutes
        $total = ((Get-Date) - [datetime]$s['e2e_grab']).TotalMinutes
        '== not imported yet: {0:N0} min since the grab, {1:N0} min since progress last moved' -f $total, $since
        if ($since -ge 15 -or $total -ge 45) { '== past the time box (15 min without progress or 45 min in all): see section 9.4' }
    }
}

function Test-E2E {
    $s = Get-State
    $id = $s['e2e_movie_id']
    $data = Get-DataDir
    $m = Invoke-Arr radarr GET "movie/$id" | Select-Object -First 1
    if (-not $m.hasFile) { return Add-Result 'E2E-IMPORT' FAIL 'Radarr has no file for the movie' }
    $movieLinux = $m.movieFile.path
    if (-not $movieLinux) { $movieLinux = $m.path.TrimEnd('/') + '/' + $m.movieFile.relativePath }
    $movieWin = Join-Path $data (($movieLinux -replace '^/data/?', '') -replace '/', '\')
    $t = @(Get-QbTorrent) | Select-Object -First 1
    $srcLinux = "$($t.content_path)"
    $srcWin = Join-Path $data (($srcLinux -replace '^/data/?', '') -replace '/', '\')
    if ($srcLinux -and (Test-Path -LiteralPath $srcWin -PathType Container)) {
        $f = Get-ChildItem -LiteralPath $srcWin -Recurse -File | Sort-Object Length -Descending | Select-Object -First 1
        $srcWin = $f.FullName
        $srcLinux = '/data/' + ($srcWin.Substring($data.TrimEnd('\').Length).TrimStart('\') -replace '\\', '/')
    }
    $fs = Invoke-Native { fsutil hardlink list $movieWin }
    $lt = (Get-Item -LiteralPath $movieWin -Force -ErrorAction SilentlyContinue).LinkType
    $st = Invoke-Native { docker exec media-stack-radarr-1 stat -c %h:%i:%s $movieLinux $srcLinux }
    $names = @($fs.Lines | Where-Object { $_ -match '^\\' })
    $parts = @($st.Lines | Where-Object { $_ -match '^\d+:\d+:\d+$' })
    $sameInode = $parts.Count -eq 2 -and $parts[0].Split(':')[1] -eq $parts[1].Split(':')[1]
    $srcExists = $srcLinux -and (Test-Path -LiteralPath $srcWin)
    $kind = if ($names.Count -ge 2 -or $lt -eq 'HardLink' -or $sameInode) { 'hardlink' } elseif ($srcExists) { 'copy' } else { 'move (the download is gone)' }
    Add-Result 'E2E-FILE' (Get-StatusOf (Test-Path -LiteralPath $movieWin)) "imported file is in the library: $movieWin"
    Add-Result 'E2E-HARDLINK' (Get-StatusOf ($kind -eq 'hardlink') 'WARN') ('the import was a {0}; fsutil lists {1} name(s) (exit {2}); LinkType {3}; container stat links:inode:size {4}' -f $kind, $names.Count, $fs.Code, $lt, ($parts -join ' '))
    $log = Invoke-Native { docker exec media-stack-radarr-1 sh -c 'grep -i -e hardlink -e copying -e imported /config/logs/radarr.txt | tail -n 20' }
    Write-Log 'e2e-radarr-log' $log.Lines | Out-Null
    $found = 0
    $deadline = (Get-Date).AddMinutes(5)
    do {
        try { $found = [int](Invoke-Jellyfin ('/Items?IncludeItemTypes=Movie&Recursive=true&SearchTerm=' + [uri]::EscapeDataString($m.title))).TotalRecordCount }
        catch {
            $u = @(Invoke-Jellyfin '/Users' | Where-Object { $_.Policy.IsAdministrator })[0]
            $found = [int](Invoke-Jellyfin ("/Users/$($u.Id)/Items?IncludeItemTypes=Movie&Recursive=true&SearchTerm=" + [uri]::EscapeDataString($m.title))).TotalRecordCount
        }
        if ($found -gt 0) { break }
        Start-Sleep -Seconds 15
    } while ((Get-Date) -lt $deadline)
    Add-Result 'E2E-JELLYFIN' (Get-StatusOf ($found -gt 0)) "Jellyfin's library has $found item(s) named $($m.title)"
}

function Invoke-E2EClean {
    $s = Get-State
    $id = $s['e2e_movie_id']
    $qb = Get-Port 'QBITTORRENT_PORT' 8080
    $t = @(Get-QbTorrent)
    Invoke-Arr radarr DELETE "movie/$($id)?deleteFiles=true&addImportExclusion=false" | Out-Null
    foreach ($x in $t) { Invoke-RestMethod -Method Post -Uri "http://localhost:$qb/api/v2/torrents/delete" -Body @{ hashes = $x.hash; deleteFiles = 'true' } -TimeoutSec 30 | Out-Null }
    Start-Sleep -Seconds 15
    try { Invoke-Jellyfin '/Library/Refresh' 'POST' | Out-Null } catch { $null = $_ }
    $data = Get-DataDir
    $now = @(Get-ChildItem -LiteralPath (Join-Path $data 'torrents'), (Join-Path $data 'media\movies') -Force -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName })
    $left = @($now | Where-Object { $_ -notin @($s['e2e_before']) })
    $stillQ = @(Get-QbTorrent).Count
    Add-Result 'E2E-CLEAN' (Get-StatusOf (-not $left -and $stillQ -eq 0)) $(if ($left -or $stillQ) { "left behind: $($left -join '; '); torrents in qBittorrent: $stillQ" } else { 'the test movie, its download and its torrent are gone' })
}

function Invoke-RebootPrep {
    Set-State 'reboot_requested' (Get-Date).ToString('o')
    Set-State 'next_section' '11'
    $s = Get-State
    Add-Result 'REBOOT-PREP' INFO ('Docker Desktop start at sign-in: {0}; panel Run key present: {1}' -f $(if ($s['docker_autostart']) { $s['docker_autostart'] } else { 'setting not found' }), [bool](Get-ItemProperty -LiteralPath $RunKey -ErrorAction SilentlyContinue).MediaStackPanel)
}

function Test-AfterReboot {
    $s = Get-State
    $boot = (Get-CimInstance Win32_OperatingSystem).LastBootUpTime
    $req = [datetime]$s['reboot_requested']
    Add-Result 'REBOOT-DONE' (Get-StatusOf ($boot -gt $req)) "last boot $($boot.ToString('s')), reboot asked for at $($req.ToString('s'))"
    $logon = (Get-Process explorer -ErrorAction SilentlyContinue | Sort-Object StartTime | Select-Object -First 1).StartTime
    $engine = ((docker info --format '{{.OSType}}' 2>$null) -join '').Trim()
    $dd = Get-Process 'Docker Desktop' -ErrorAction SilentlyContinue | Sort-Object StartTime | Select-Object -First 1
    $ddAfter = if ($dd -and $logon) { '{0:N0} s after sign-in' -f ($dd.StartTime - $logon).TotalSeconds } else { 'not running' }
    Add-Result 'REBOOT-DOCKER' (Get-StatusOf ($engine -eq 'linux')) "engine: $(if ($engine) { $engine } else { 'not answering' }); Docker Desktop started $ddAfter"
    $latest = $null
    foreach ($svc in 'gluetun', 'qbittorrent', 'prowlarr', 'sonarr', 'radarr', 'jellyfin', 'caddy') {
        $t = ((docker inspect --format '{{.State.StartedAt}}' "media-stack-$svc-1" 2>$null) -join '') -replace '(\.\d{7})\d+', '$1'
        if ($t) { $d = [datetime]::Parse($t).ToLocalTime(); if (-not $latest -or $d -gt $latest) { $latest = $d } }
    }
    if ($latest -and $logon) { Add-Result 'REBOOT-STACK-UP' INFO ('the last app container started {0:N0} s after sign-in' -f ($latest - $logon).TotalSeconds) }
    if ($s['panel_expected'] -or (Test-Path -LiteralPath (Join-Path $Root 'panel\panel.ps1'))) {
        $hello = ((& curl.exe -s -m 10 "http://127.0.0.1:$(Get-PanelPort)/api/hello") -join '')
        $logonProc = @(Get-CimInstance Win32_Process -Filter "Name = 'powershell.exe'" | Where-Object { $_.CommandLine -match 'panel\\panel\.ps1"?\s+-Logon' })
        Add-Result 'REBOOT-PANEL' (Get-StatusOf ($hello -match 'media-stack-panel')) ('panel answers without being opened: {0}; started by the Run key (-Logon): {1}' -f ($hello -match 'media-stack-panel'), ($logonProc.Count -gt 0))
    }
    Set-State 'next_section' '11'
}

function Test-Leftover([string]$Label) {
    $s = Get-State
    $p = "$Label-"
    $engine = ((docker info --format '{{.OSType}}' 2>$null) -join '').Trim()
    if ($engine -eq 'linux') {
        $c = @(docker ps -aq --filter $Project)
        Add-Result ($p + 'CONTAINERS') (Get-StatusOf ($c.Count -eq 0)) "$($c.Count) media-stack container(s) left"
        $v = @(docker volume ls -q --filter $Project)
        Add-Result ($p + 'VOLUMES') (Get-StatusOf ($v.Count -eq 0)) "$($v.Count) media-stack volume(s) left: $($v -join ', ')"
        $n = @(docker network ls -q --filter $Project)
        Add-Result ($p + 'NETWORKS') (Get-StatusOf ($n.Count -eq 0)) "$($n.Count) media-stack network(s) left"
        $imgs = @(docker image ls --format '{{.Repository}}:{{.Tag}}' | Where-Object { $_ -match $StackImages })
        $new = @($imgs | Where-Object { $_ -notin @($s['preexisting_images']) })
        Add-Result ($p + 'IMAGES') (Get-StatusOf ($new.Count -eq 0)) $(if ($new) { 'images left: ' + ($new -join ', ') } else { 'no stack images left (beyond those present before the test)' })
        Add-Result ($p + 'DOCKER-KEPT') PASS 'Docker Desktop is still installed and running'
    } else {
        Add-Result ($p + 'DOCKER') FAIL 'Docker is not running Linux containers, so containers, volumes and images could not be checked'
    }
    Add-Result ($p + 'FOLDER') (Get-StatusOf (-not (Test-Path -LiteralPath $Root))) "%USERPROFILE%\media-stack exists: $(Test-Path -LiteralPath $Root)"
    $hostsLeft = Select-String -LiteralPath $HostsPath -Pattern 'media-stack' -SimpleMatch -Quiet
    Add-Result ($p + 'HOSTS') (Get-StatusOf (-not $hostsLeft)) "media-stack lines in the hosts file: $([bool]$hostsLeft)"
    $tp = $s['ca_thumbprint']
    $certs = @(Get-ChildItem Cert:\CurrentUser\Root | Where-Object { ($tp -and $_.Thumbprint -eq $tp) -or $_.Subject -match 'media-stack' })
    Add-Result ($p + 'CA') (Get-StatusOf ($certs.Count -eq 0)) "media-stack certificates in CurrentUser\Root: $($certs.Count)"
    $run = Get-ItemProperty -LiteralPath $RunKey -ErrorAction SilentlyContinue
    $runLeft = $run -and $run.PSObject.Properties.Name -contains 'MediaStackPanel'
    Add-Result ($p + 'RUNKEY') (Get-StatusOf (-not $runLeft)) "MediaStackPanel Run value present: $([bool]$runLeft)"
    $links = @(foreach ($f in [Environment]::GetFolderPath('Programs'), [Environment]::GetFolderPath('Desktop')) { Get-ChildItem -LiteralPath $f -Filter 'Media Stack*.lnk' -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName } })
    Add-Result ($p + 'SHORTCUTS') (Get-StatusOf ($links.Count -eq 0)) $(if ($links) { 'left: ' + ($links -join '; ') } else { 'no Media Stack shortcuts' })
    $appData = $env:LOCALAPPDATA -and (Test-Path -LiteralPath (Join-Path $env:LOCALAPPDATA 'media-stack'))
    Add-Result ($p + 'APPDATA') (Get-StatusOf (-not $appData)) "%LOCALAPPDATA%\media-stack exists: $([bool]$appData)"
    $guid = '[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}'
    $tmp = @(Get-ChildItem -LiteralPath ([IO.Path]::GetTempPath()) -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name -match "^(mullvad|media-stack)-$guid(\.zip)?$" })
    Add-Result ($p + 'TEMP') (Get-StatusOf ($tmp.Count -eq 0)) "installer temp items left: $($tmp.Count)"
    $procs = @(Get-CimInstance Win32_Process -Filter "Name = 'powershell.exe'" | Where-Object { $_.CommandLine -match 'panel\\panel\.ps1' })
    Add-Result ($p + 'PANEL-PROCESS') (Get-StatusOf ($procs.Count -eq 0)) "panel processes still running: $($procs.Count)"
    $ports = @(@($s['ports']) + @(Get-PanelPort) | Where-Object { $_ } | Select-Object -Unique | Where-Object { [int]$_ -notin @($s['ports_taken_before']) })
    $busy = @($ports | Where-Object { (Get-Listener ([int]$_)).Count -gt 0 })
    Add-Result ($p + 'PORTS') (Get-StatusOf ($busy.Count -eq 0)) $(if ($busy) { 'still listening: ' + ($busy -join ', ') } else { 'none of the stack ports is listening' })
    $data = $s['data_dir']
    $sentOk = $s['sentinel'] -and (Test-Path -LiteralPath $s['sentinel']) -and ([IO.File]::ReadAllText($s['sentinel']) -eq $s['sentinel_text'])
    $subs = @('torrents', 'media\tv', 'media\movies' | Where-Object { Test-Path -LiteralPath (Join-Path $data $_) })
    Add-Result ($p + 'LIBRARY-KEPT') (Get-StatusOf ((Test-Path -LiteralPath $data) -and $sentOk -and $subs.Count -eq 3)) ('library folder exists: {0}; test file unchanged: {1}; subfolders kept: {2}' -f (Test-Path -LiteralPath $data), [bool]$sentOk, ($subs -join ', '))
}

function Import-Transcript([string]$Path, [string]$Label) {
    $text = [IO.File]::ReadAllText($Path)
    [IO.File]::WriteAllText((Join-Path $Logs "$Label.txt"), (Protect-Text $text), $Utf8)
    $st = [regex]::Match($text, 'Start time:\s*(\d{14})')
    $en = [regex]::Match($text, 'End time:\s*(\d{14})')
    if ($st.Success -and $en.Success) {
        $a = [datetime]::ParseExact($st.Groups[1].Value, 'yyyyMMddHHmmss', $null)
        $b = [datetime]::ParseExact($en.Groups[1].Value, 'yyyyMMddHHmmss', $null)
        foreach ($pair in @(@($a, 'start'), @($b, 'end'))) {
            $line = [ordered]@{ time = $pair[0].ToString('o'); phase = $Label; event = $pair[1] } | ConvertTo-Json -Compress
            [IO.File]::AppendAllText((Join-Path $Work 'phases.jsonl'), $line + "`n", $Utf8)
        }
        '{0}: {1:N1} min' -f $Label, ($b - $a).TotalMinutes
    } else { 'no start or end time in the transcript' }
    "Saved the redacted transcript as logs\$Label.txt. Ask the human before deleting $Path."
}

function Test-Https {
    $domain = Get-Setting 'HTTPS_DOMAIN'
    if (-not $domain) { return Add-Result 'HTTPS' SKIP 'HTTPS_DOMAIN is not set in .env' }
    $port = Get-Port 'HTTPS_PORT' 443
    $sfx = if ($port -ne 443) { ":$port" } else { '' }
    $httpPort = Get-Port 'HTTP_PORT' 80
    $hsfx = if ($httpPort -ne 80) { ":$httpPort" } else { '' }
    $tp = Get-Setting 'HTTPS_CA_THUMBPRINT'
    Set-State 'ca_thumbprint' $tp
    $ca = Get-ChildItem Cert:\CurrentUser\Root | Where-Object { $_.Thumbprint -eq $tp } | Select-Object -First 1
    $nc = if ($ca) { $ca.Extensions | Where-Object { $_.Oid.Value -eq '2.5.29.30' } | Select-Object -First 1 }
    $ncText = if ($nc) { ($nc.Format($false) -replace '\s+', ' ') } else { 'none' }
    $caOk = $ca -and -not $ca.HasPrivateKey -and $ncText -match [regex]::Escape($domain)
    Add-Result 'HTTPS-CA' (Get-StatusOf $caOk) $(if ($ca) { 'trusted, thumbprint {0}, subject {1}, expires {2:yyyy-MM-dd}, has private key {3}, name constraint: {4}' -f $tp, $ca.Subject, $ca.NotAfter, $ca.HasPrivateKey, $ncText } else { "no certificate with thumbprint $tp in CurrentUser\Root" })
    $keyFiles = @(Get-ChildItem -LiteralPath (Join-Path $Root 'https') -File | Where-Object { [IO.File]::ReadAllText($_.FullName) -match 'PRIVATE KEY' } | ForEach-Object { $_.Name })
    Add-Result 'HTTPS-CA-KEY-GONE' (Get-StatusOf (($keyFiles -join ',') -eq 'key.pem')) "files in https\ that hold a private key: $($keyFiles -join ', ')"
    $names = @($Apps | ForEach-Object { "$($_.Name).$domain" })
    $hostsLines = [IO.File]::ReadAllLines($HostsPath)
    $begin = [Array]::FindIndex($hostsLines, [Predicate[string]] { param($l) $l -match '^\s*# BEGIN media-stack' })
    $end = [Array]::FindIndex($hostsLines, [Predicate[string]] { param($l) $l -match '^\s*# END media-stack' })
    $block = if ($begin -ge 0 -and $end -gt ($begin + 1)) { @($hostsLines[($begin + 1)..($end - 1)]) } else { @() }
    $hostsOk = @($names | Where-Object { "127.0.0.1 $_" -notin $block }).Count -eq 0 -and $block.Count -eq $names.Count
    Add-Result 'HTTPS-HOSTS' (Get-StatusOf $hostsOk) "hosts block lines: $($block -join '; ')"
    foreach ($n in $names) {
        $addr = try { ([Net.Dns]::GetHostAddresses($n) | ForEach-Object { $_.IPAddressToString }) -join ',' } catch { 'unresolved' }
        $plain = Invoke-Native { curl.exe -sS -o NUL -m 15 -w '%{http_code}' "https://$n$sfx/" }
        $status = if ($plain.Code -eq 0 -and (Test-Answered $plain.Text)) { 'PASS' } else { 'FAIL' }
        $detail = "resolves to $addr; curl.exe (Schannel, no -k): $($plain.Text)"
        if ($status -eq 'FAIL' -and $plain.Text -match '0x80092012|revocation') {
            $nr = Invoke-Native { curl.exe -sS -o NUL -m 15 --ssl-no-revoke -w '%{http_code}' "https://$n$sfx/" }
            if ($nr.Code -eq 0 -and (Test-Answered $nr.Text)) { $status = 'WARN'; $detail += "; with --ssl-no-revoke: $($nr.Text) (trusted, but Schannel cannot check revocation for this certificate)" }
        }
        $ps = try { (Invoke-WebRequest -UseBasicParsing -Uri "https://$n$sfx/" -TimeoutSec 20 -ErrorAction Stop).StatusCode } catch { $_.Exception.Message }
        $detail += "; Invoke-WebRequest: $ps"
        if ($status -eq 'PASS' -and "$ps" -notmatch '^[23]\d\d$') { $status = 'WARN' }
        Add-Result "HTTPS-$($n.Split('.')[0])" $status $detail
    }
    $red = ((& curl.exe -s -o NUL -m 10 -w '%{redirect_url}' --resolve "sonarr.${domain}:${httpPort}:127.0.0.1" "http://sonarr.$domain$hsfx/") -join '')
    Add-Result 'HTTPS-REDIRECT' (Get-StatusOf ($red -eq "https://sonarr.$domain$sfx/")) "http://sonarr.$domain$hsfx/ redirects to $red"
    $outside = [ordered]@{
        "other.$domain" = Invoke-Native { curl.exe -sS -o NUL -m 10 -w '%{http_code}' --resolve "other.${domain}:${port}:127.0.0.1" "https://other.$domain$sfx/" }
        '127.0.0.1'      = Invoke-Native { curl.exe -sS -o NUL -m 10 -w '%{http_code}' "https://127.0.0.1:$port/" }
        'sonarr.localhost' = Invoke-Native { curl.exe -sS -o NUL -m 10 -w '%{http_code}' --resolve "sonarr.localhost:${port}:127.0.0.1" "https://sonarr.localhost:$port/" }
    }
    $served = @($outside.Keys | Where-Object { $outside[$_].Code -eq 0 -and (Test-Answered $outside[$_].Text) })
    Add-Result 'HTTPS-OUTSIDE-NAME' (Get-StatusOf ($served.Count -eq 0)) (($outside.Keys | ForEach-Object { '{0}: curl exit {1} {2}' -f $_, $outside[$_].Code, ($outside[$_].Text -replace '\s+', ' ') }) -join ' / ')
    Add-Result 'HTTPS-LISTEN' (Get-StatusOf (Test-LoopbackOnly $port)) "port $port listens on $((Get-Listener $port) -join ',')"
}

function Read-PemCertificate([string]$Path) {
    $t = [IO.File]::ReadAllText($Path)
    if ($t -match '-----BEGIN CERTIFICATE-----([A-Za-z0-9+/=\s]+)-----END CERTIFICATE-----') {
        New-Object Security.Cryptography.X509Certificates.X509Certificate2 -ArgumentList (, [Convert]::FromBase64String(($Matches[1] -replace '\s', '')))
    }
}

function Get-ChainFlag($Leaf, $Ca) {
    $chain = New-Object Security.Cryptography.X509Certificates.X509Chain
    $chain.ChainPolicy.RevocationMode = 'NoCheck'
    $chain.ChainPolicy.VerificationFlags = 'AllowUnknownCertificateAuthority'
    [void]$chain.ChainPolicy.ExtraStore.Add($Ca)
    [void]$chain.Build($Leaf)
    $f = @($chain.ChainStatus | ForEach-Object { "$($_.Status)" })
    $chain.Reset()
    if ($f) { $f -join ',' } else { 'NoError' }
}

function Test-NameConstraint {
    # A throwaway authority made the way the installer makes one, plus two certificates it signs for
    # names outside its domain. Windows' own chain engine must refuse those two. Nothing is trusted.
    $img = ((docker inspect --format '{{.Config.Image}}' media-stack-jellyfin-1 2>$null) -join '').Trim()
    $dir = Join-Path $Work 'nc-test'
    Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    $r = Invoke-Native { docker run --rm --network none -v "$Root\caddy:/caddy:ro" -v "${dir}:/out" -e 'CERTS_TEST_OUTSIDE=DNS:sonarr.example.com IP:127.0.0.1' --entrypoint sh $img /caddy/certs.sh local nc-test.home.arpa }
    Write-Log 'https-nameconstraint' $r.Lines | Out-Null
    try {
        $ca = Read-PemCertificate (Join-Path $dir 'ca.pem')
        $inside = Get-ChainFlag (Read-PemCertificate (Join-Path $dir 'cert.pem')) $ca
        $outs = @(foreach ($f in Get-ChildItem -LiteralPath $dir -Filter 'outside-*.pem') {
            $c = Read-PemCertificate $f.FullName
            $san = ($c.Extensions | Where-Object { $_.Oid.Value -eq '2.5.29.17' } | Select-Object -First 1).Format($false)
            '{0} -> {1}' -f $san, (Get-ChainFlag $c $ca)
        })
        $ok = $inside -notmatch 'NameConstraint' -and $outs.Count -ge 2 -and @($outs | Where-Object { $_ -notmatch 'NameConstraint' }).Count -eq 0
        Add-Result 'HTTPS-NAMECONSTRAINT' (Get-StatusOf $ok) ('certs.sh exit {0}; in-domain certificate: {1}; outside: {2}' -f $r.Code, $inside, ($outs -join ' / '))
    } catch {
        Add-Result 'HTTPS-NAMECONSTRAINT' FAIL "could not check: $($_.Exception.Message); certs.sh exit $($r.Code)"
    } finally {
        Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Save-StackLog([string]$Label) {
    Push-Location -LiteralPath $Root
    foreach ($svc in $Services) {
        $r = Invoke-Native { docker compose logs --no-color --timestamps --tail 400 $svc }
        Write-Log "stack-$Label-$svc" $r.Lines | Out-Null
    }
    $ps = Invoke-Native { docker compose ps -a }
    Write-Log "stack-$Label-ps" $ps.Lines | Out-Null
    Pop-Location
    $ins = foreach ($svc in $Services) { docker inspect --format '{{.Name}} status={{.State.Status}} health={{if .State.Health}}{{.State.Health.Status}}{{end}} exit={{.State.ExitCode}} restarts={{.RestartCount}} started={{.State.StartedAt}}' "media-stack-$svc-1" 2>$null }
    Write-Log "stack-$Label-inspect" $ins | Out-Null
    $v = Invoke-Native { docker version }
    Write-Log "docker-$Label-version" $v.Lines | Out-Null
    if ($env:LOCALAPPDATA) {
        foreach ($f in @(Get-ChildItem -LiteralPath (Join-Path $env:LOCALAPPDATA 'media-stack\logs') -File -ErrorAction SilentlyContinue)) {
            Write-Log "panel-$Label-$($f.BaseName)" ([IO.File]::ReadAllLines($f.FullName)) | Out-Null
        }
    }
    "Saved the stack's logs as logs\stack-$Label-*.txt"
}

function Get-Diagnostic([string]$Id) {
    $out = New-Object System.Collections.Generic.List[string]
    $blocks = @(
        { docker compose ps -a },
        { docker info --format '{{.OSType}} {{.ServerVersion}} {{.KernelVersion}} mem={{.MemTotal}}' },
        { docker compose logs --no-color --timestamps --tail 150 },
        { docker system df },
        { Get-NetTCPConnection -State Listen -ErrorAction SilentlyContinue | Where-Object { $_.LocalPort -in 80, 443, 7878, 8080, 8096, 8989, 9696, 8765 } | Format-Table LocalAddress, LocalPort, OwningProcess -AutoSize | Out-String },
        { [IO.DriveInfo]::GetDrives() | Where-Object { $_.IsReady } | ForEach-Object { '{0} {1:N1} GB free' -f $_.Name, ($_.AvailableFreeSpace / 1GB) } }
    )
    if (Test-Path -LiteralPath $Root) { Push-Location -LiteralPath $Root }
    foreach ($b in $blocks) {
        $out.Add("## $b")
        $r = Invoke-Native $b
        foreach ($l in $r.Lines) { $out.Add("$l") }
    }
    if (Test-Path -LiteralPath $Root) { Pop-Location }
    $text = Write-Log "diag-$Id" $out
    ($text -split "`r`n" | Select-Object -Last 40) -join "`r`n"
    "Full diagnostics in logs\diag-$Id.txt"
}

function Show-Status {
    $s = Get-State
    "next section: $($s['next_section'])"
    $last = [ordered]@{}
    foreach ($line in @(Get-Content -LiteralPath (Join-Path $Work 'results.jsonl') -ErrorAction SilentlyContinue)) { if ($line.Trim()) { $r = $line | ConvertFrom-Json; $last[$r.id] = $r } }
    foreach ($r in $last.Values) { '{0,-4} {1,-28} {2}' -f $r.status, $r.id, $(if ($r.detail.Length -gt 110) { $r.detail.Substring(0, 110) + '...' } else { $r.detail }) }
}

function New-Report {
    $s = Get-State
    $last = [ordered]@{}
    foreach ($line in [IO.File]::ReadAllLines((Join-Path $Work 'results.jsonl'))) { if ($line.Trim()) { $r = $line | ConvertFrom-Json; $last[$r.id] = $r } }
    $counts = ($last.Values | Group-Object status | ForEach-Object { "$($_.Count) $($_.Name)" }) -join ', '
    $md = New-Object System.Collections.Generic.List[string]
    $md.Add('# media-stack test report')
    $md.Add('')
    $panel = $s['panel_expected'] -or $last.Contains('PANEL-PRESENT')
    $need = @($MustPass) + $(if ($panel) { $MustPassPanel } else { @() })
    $blocking = New-Object System.Collections.Generic.List[string]
    foreach ($pat in $need) {
        $hit = @($last.Values | Where-Object { $_.id -like $pat })
        if (-not $hit) { $blocking.Add("$pat (not run)"); continue }
        foreach ($r in $hit) { if ($r.status -in 'FAIL', 'SKIP') { $blocking.Add("$($r.id) ($($r.status))") } }
    }
    $md.Add(('- Release candidate: **{0}** (commit {1})' -f $s['tag'], $s['tag_commit']))
    $md.Add(('- Installed: {0}' -f $s['installed_commit']))
    $md.Add(('- Tested {0} to {1}; results: {2}' -f ([datetime]$s['started']).ToString('yyyy-MM-dd HH:mm'), (Get-Date -Format 'yyyy-MM-dd HH:mm'), $counts))
    $md.Add('')
    $md.Add('## Summary')
    $md.Add('')
    $md.Add('TODO (agent): one paragraph: what worked, what failed, and what the end user would notice.')
    $md.Add('')
    $md.Add('## Must-pass checks')
    $md.Add('')
    if ($blocking.Count) { foreach ($b in $blocking) { $md.Add("- BLOCKING: $b") } } else { $md.Add("- All $($need.Count) must-pass checks passed (WARN allowed).") }
    $md.Add('')
    $md.Add('## Results')
    $md.Add('')
    $md.Add('| Check | Result | Detail |')
    $md.Add('| --- | --- | --- |')
    foreach ($r in $last.Values) {
        $d = ($r.detail -replace '\|', '\|' -replace '\r?\n', ' ')
        if ($d.Length -gt 400) { $d = $d.Substring(0, 400) + '...' }
        $md.Add("| $($r.id) | $($r.status) | $d |")
    }
    $md.Add('')
    $md.Add('## Environment')
    $md.Add('')
    $md.Add('```text')
    $pre = Join-Path $Logs 'preflight.txt'
    if (Test-Path -LiteralPath $pre) { foreach ($l in ([IO.File]::ReadAllText($pre) -split '---- [0-9T:-]+\r?\n' | Where-Object { $_.Trim() } | Select-Object -Last 1) -split "`r?`n") { if ($l.Trim()) { $md.Add($l) } } }
    $md.Add('```')
    $md.Add('')
    $md.Add('## Timings')
    $md.Add('')
    $md.Add('| Phase | Minutes |')
    $md.Add('| --- | --- |')
    $ph = @(Get-Content -LiteralPath (Join-Path $Work 'phases.jsonl') -ErrorAction SilentlyContinue | ForEach-Object { $_ | ConvertFrom-Json })
    foreach ($name in @($ph | ForEach-Object { $_.phase } | Select-Object -Unique)) {
        $st = $ph | Where-Object { $_.phase -eq $name -and $_.event -eq 'start' } | Select-Object -First 1
        $en = $ph | Where-Object { $_.phase -eq $name -and $_.event -eq 'end' } | Select-Object -Last 1
        $mins = if ($st -and $en) { '{0:N1}' -f ([datetime]$en.time - [datetime]$st.time).TotalMinutes } else { 'not finished' }
        $md.Add("| $name | $mins |")
    }
    foreach ($h in 'Failures and diagnosis', 'Suggested fixes for the operator', 'Slowness and other observations', 'What the tester saw', 'Local patches') {
        $md.Add('')
        $md.Add("## $h")
        $md.Add('')
        $md.Add('TODO (agent): see TESTING.md section 16.')
    }
    $md.Add('')
    $md.Add('## Verdict')
    $md.Add('')
    if ($blocking.Count) {
        $md.Add(('**Ready to hand over: no.** {0} must-pass check(s) failed or did not run: {1}. A fix needs a new release candidate tag and a re-test.' -f $blocking.Count, ($blocking -join ', ')))
    } else {
        $md.Add(('**Ready to hand over: yes.** Every must-pass check passed for {0}.' -f $s['tag']))
    }
    $outDir = $s['out_dir']
    if (-not $outDir) { $outDir = $Work }
    $path = Join-Path $outDir "media-stack-test-report-$($s['tag']).md"
    [IO.File]::WriteAllText($path, (Protect-Text ($md -join "`r`n")), $Utf8)
    "Wrote $path. Fill in every TODO, then run: mst pack"
}

function Invoke-Pack {
    $s = Get-State
    $outDir = $s['out_dir']
    if (-not $outDir) { $outDir = $Work }
    $report = Join-Path $outDir "media-stack-test-report-$($s['tag']).md"
    if (-not (Test-Path -LiteralPath $report)) { throw 'Run mst report first.' }
    if ([IO.File]::ReadAllText($report) -match 'TODO \(agent\)') { 'WARNING: the report still has TODO sections.' }
    [IO.File]::WriteAllText($report, (Protect-Text ([IO.File]::ReadAllText($report))), $Utf8)
    $stage = Join-Path $env:TEMP ('mst-pack-' + [guid]::NewGuid())
    New-Item -ItemType Directory -Force -Path (Join-Path $stage 'logs') | Out-Null
    foreach ($f in Get-ChildItem -LiteralPath $Logs -Recurse -File) {
        $rel = $f.FullName.Substring($Logs.Length).TrimStart('\')
        $dest = Join-Path (Join-Path $stage 'logs') $rel
        New-Item -ItemType Directory -Force -Path (Split-Path $dest -Parent) | Out-Null
        if (Test-TextFile $f.FullName) { [IO.File]::WriteAllText($dest, (Protect-Text ([IO.File]::ReadAllText($f.FullName))), $Utf8) }
    }
    foreach ($n in 'results.jsonl', 'phases.jsonl', 'state.json') {
        $p = Join-Path $Work $n
        if (Test-Path -LiteralPath $p) { [IO.File]::WriteAllText((Join-Path $stage $n), (Protect-Text ([IO.File]::ReadAllText($p))), $Utf8) }
    }
    foreach ($f in Get-ChildItem -LiteralPath $Work -Filter 'snapshot-*.json') { [IO.File]::WriteAllText((Join-Path $stage $f.Name), (Protect-Text ([IO.File]::ReadAllText($f.FullName))), $Utf8) }
    Copy-Item -LiteralPath $report -Destination $stage
    $zip = Join-Path $outDir "media-stack-test-logs-$($s['tag']).zip"
    Remove-Item -LiteralPath $zip -ErrorAction SilentlyContinue
    Compress-Archive -Path (Join-Path $stage '*') -DestinationPath $zip
    Remove-Item -LiteralPath $stage -Recurse -Force
    $check = Join-Path $env:TEMP ('mst-check-' + [guid]::NewGuid())
    Expand-Archive -LiteralPath $zip -DestinationPath $check
    $files = @(Get-ChildItem -LiteralPath $check -Recurse -File).Count
    $hits = @(Find-Secret $check) + @(Find-Secret $report)
    Remove-Item -LiteralPath $check -Recurse -Force
    if ($hits) {
        $hits
        "SELF-CHECK FAILED: $($hits.Count) finding(s). Do not hand anything over. Fix them (section 16.3) and run mst pack again."
    } else {
        "SELF-CHECK PASSED: $files files in the zip and the report, no secret patterns, no secret literals, no user or computer name, no real public IP."
        "Report: $report"
        "Logs:   $zip"
    }
}

# ------------------------------------------------------------------------------------------------

$a = $Rest
switch ($Command) {
    'init' { Invoke-Init @a }
    'vpnfile' { Test-VpnFile }
    'preflight' { Invoke-Preflight }
    'start-install' { Start-Detached 'install-run' $a[0] }
    'start-install-new-vpn' { Set-State "$($a[0])-vpn-replace" $true; Start-Detached 'install-run' $a[0] }
    'install-run' { Invoke-InstallRun $a[0] }
    'start-uninstall' { Start-Detached 'uninstall-run' $a[0] }
    'uninstall-run' { Invoke-UninstallRun $a[0] }
    'poll' { if ($a.Count -gt 1) { Invoke-Poll $a[0] ([int]$a[1]) } else { Invoke-Poll $a[0] } }
    'install-check' { Test-InstallLog $a[0] $a[1] }
    'uninstall-check' { Test-UninstallLog $a[0] $a[1] }
    'commit-check' { Test-InstalledCommit $a[0] }
    'sentinel' { New-Sentinel }
    'health' { Test-Health $a[0] }
    'vpn' { Test-Vpn $a[0] }
    'vpn-apps' { Test-VpnApps $a[0] }
    'ports' { Test-PortsBound $a[0] }
    'qbit-guard' { Test-QbitGuard }
    'tv-user' { Test-ViewerAccount }
    'indexers' { Test-Indexer }
    'timezone' { Test-TimeZone }
    'killswitch' { Test-KillSwitch }
    'dnsleak' { Test-DnsLeak $a[0] }
    'caddy' { Test-Caddy $a[0] }
    'bind' { Test-Bind }
    'smoke' { Test-Smoke $a[0] }
    'resources' { Get-Resource $a[0] }
    'snapshot' { Save-Snapshot $a[0] }
    'compare' { Compare-Snapshot $a[0] $a[1] $a[2] }
    'panel-find' { Find-PanelSource }
    'panel-api' { Test-PanelApi $a[0] $a[1] $a[2] }
    'panel-reg' { Test-PanelRegistration $a[0] }
    'bundle' { Test-Bundle $a[0] $a[1] }
    'e2e-add' { if ($a.Count) { Invoke-E2EAdd $a[0] } else { Invoke-E2EAdd } }
    'e2e-grab' { Invoke-E2EGrab ([int]$a[0]) }
    'e2e-wait' { if ($a.Count) { Invoke-E2EWait ([int]$a[0]) } else { Invoke-E2EWait } }
    'e2e-verify' { Test-E2E }
    'e2e-clean' { Invoke-E2EClean }
    'reboot-prep' { Invoke-RebootPrep }
    'reboot-check' { Test-AfterReboot }
    'leftovers' { Test-Leftover $a[0] }
    'transcript' { Import-Transcript $a[0] $a[1] }
    'https' { Test-Https }
    'https-nc' { Test-NameConstraint }
    'save-logs' { Save-StackLog $a[0] }
    'diag' { Get-Diagnostic $a[0] }
    'result' { Add-Result $a[0] $a[1] (($a | Select-Object -Skip 2) -join ' ') }
    'phase' { Set-Phase $a[0] $a[1] }
    'next' { Set-State 'next_section' $a[0]; "next section: $($a[0])" }
    'secret-check' { $h = @(Find-Secret $a[0]); if ($h) { $h } else { 'no findings' } }
    'status' { Show-Status }
    'report' { New-Report }
    'pack' { Invoke-Pack }
    default { "Unknown command '$Command'. See TESTING.md." }
}
```
<!-- END mst.ps1 -->
