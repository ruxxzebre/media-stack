# media-stack

Sonarr, Radarr, Prowlarr, qBittorrent, FlareSolverr and Jellyfin for Windows, all set up and wired
together, with torrent and indexer traffic going through Mullvad. Running one line installs it.

## What you need

- Windows 10 or 11 with Docker Desktop. The installer installs Docker Desktop if it's missing.
- A Mullvad account and its **WireGuard file** (see below).
- Enough free disk space for downloads and the library.

## 1. Get the Mullvad WireGuard file

1. Sign in at <https://mullvad.net/account> with the account number.
2. Open **WireGuard configuration**. Generate a key; it counts as one of the account's 5 devices.
3. Pick a country (and city or server, if you like) and download the **file**. A single `.conf` or a
   `.zip` with many servers both work.

Keep the file private: anyone who has it can use the VPN account.

## 2. Install

Open **PowerShell** (Start menu → type `PowerShell`) and run:

```powershell
irm https://raw.githubusercontent.com/ruxxzebre/media-stack/main/install.ps1 | iex
```

The installer asks for three things:

- **The Mullvad file.** Drag it into the window and press Enter.
- **The library folder.** By default it's `Media` on the drive with the most free space.
- **A Jellyfin password.** Press Enter to have one generated.

It also offers [HTTPS on a domain of your choice](#https-on-your-own-domain); press Enter to skip it.

It then downloads the apps, starts them, and connects them to each other. At the end it checks that
Mullvad sees the connection as coming from its VPN.

If Docker Desktop was just installed: restart the computer, open Docker Desktop once and accept its
terms, then run the same line again.

## 3. Use it

| App | Address | Or | What for |
| --- | --- | --- | --- |
| Jellyfin | <http://jellyfin.localhost> | <http://localhost:8096> | Watching. User `admin`; the password is in `%USERPROFILE%\media-stack\.env`. |
| Sonarr | <http://sonarr.localhost> | <http://localhost:8989> | TV shows: **Add New**, pick a show, quality profile **WEB-1080p**. |
| Radarr | <http://radarr.localhost> | <http://localhost:7878> | Movies: **Add New**, pick a movie, quality profile **HD Bluray + WEB**. |
| Prowlarr | <http://prowlarr.localhost> | <http://localhost:9696> | Indexers (torrent sites). Five public ones are already added. |
| qBittorrent | <http://qbittorrent.localhost> | <http://localhost:8080> | Downloads in progress. |

Chrome, Edge and Firefox send every `*.localhost` name to this computer on their own, so those
addresses need no setup. If another program already used one of these ports, the installer picked the
next free one; it prints the actual addresses at the end, and the ports are in `.env`.

Sonarr and Radarr search through Prowlarr, send downloads to qBittorrent, and move finished files
into the library, where Jellyfin picks them up. Other devices on the same network can watch at
`http://<this computer's IP>:8096`. The other pages are reachable from this computer only and have no
login.

## HTTPS on your own domain

Optional. Type a domain when the installer asks, for example `mystuff.home.arpa` (`home.arpa` is
reserved for home networks, so it never clashes with a real site) or a domain you own. The apps then
also open at `https://jellyfin.<domain>`, `https://sonarr.<domain>`, `https://radarr.<domain>`,
`https://prowlarr.<domain>` and `https://qbittorrent.<domain>`, without certificate warnings.

The installer adds those five names to the Windows hosts file, pointing at this computer, in a block
marked `# BEGIN media-stack` / `# END media-stack`. Changing the hosts file needs administrator rights,
so Windows asks for permission for that one step. If you say no, the installer prints the lines to add
by hand.

Where the certificate comes from:

- **Made by the installer (press Enter).** It creates a certificate authority that can only vouch for
  names under your domain (a name constraint; it can't sign for any other site or for an IP address),
  issues the certificate for the five names with it, and then destroys the authority's private key.
  Only the authority's certificate is added to your Windows user's trusted root certificates. Windows
  shows a security warning asking whether to install it; check that the thumbprint matches the one the
  installer prints, then click **Yes**. The certificate lasts 825 days. Running the installer again
  renews it once it has under 30 days left. Because the key is gone, a renewal is a new authority, and
  Windows asks again.
- **Your own files.** Drag in a PEM certificate and its key, for example `fullchain.pem` and
  `privkey.pem` from Let's Encrypt for a domain you own. It must cover the five names (a
  `*.<domain>` wildcard does). Nothing is added to the trust store. When you renew it, run the
  installer again, type the same domain and drag in the new files.

Browsers: Chrome and Edge use the Windows certificate store. Firefox 120 and later also trusts root
certificates you add to Windows (**Settings > Privacy & Security > Certificates**, "Allow Firefox to
automatically trust third-party root certificates you install"); restart Firefox after the install.
All three read the hosts file. If a name doesn't open, check that the browser's secure DNS setting
isn't skipping it.

Other devices on the network get none of this. They don't trust the authority and don't know the
names. The HTTPS port is also bound to this computer only, because Sonarr, Radarr, Prowlarr and
qBittorrent have no login. For Jellyfin on a TV or phone, keep using `http://<this computer's IP>:8096`.
Making the HTTPS names work elsewhere would take all of these: DNS for the names pointing at this
computer (on your router or a DNS server such as Pi-hole), the authority's certificate
`%USERPROFILE%\media-stack\https\ca.pem` installed on each device, and the HTTPS port opened to the
network in `docker-compose.yml`. That last step would put the login-free pages on your network, so
the installer doesn't do it.

To change the domain, or switch HTTPS off, run the installer again and type the new domain or `OFF`.
Switching it off removes the hosts lines and the certificate (Windows asks to confirm both).

To add a private tracker, add it in Prowlarr and it appears in Sonarr and Radarr on its own. For a
site behind a Cloudflare check, give the indexer the `flaresolverr` tag.

## Updating, stopping, starting

- **Update:** nothing to do. When a new release is out, the Media Stack page installs it on its own,
  at night or within half an hour of signing in, at most once a day. If that update fails, it puts
  the previous release back. **Settings > Updates** shows the last result, has an **Update** button,
  and a switch to turn the automatic updates off. Running the install line again also updates.
  Settings, the VPN file and the library are always kept. To switch VPN servers, use
  **Replace VPN file** on the page (or answer `N` when the installer asks about the VPN file).
- **Stop or start:** use Docker Desktop's **Containers** page (the `media-stack` group). The stack
  starts again on its own when Docker Desktop starts.

## Removing it

Open **PowerShell** and run:

```powershell
irm https://raw.githubusercontent.com/ruxxzebre/media-stack/main/uninstall.ps1 | iex
```

(Or run `uninstall.ps1` from `%USERPROFILE%\media-stack`.) It asks once, then removes:

- the containers, the network, the volumes (every app's settings, the API keys) and the app images,
- the `%USERPROFILE%\media-stack` folder, including `.env` (the Jellyfin password), the Mullvad
  file `gluetun\wireguard\wg0.conf` and the HTTPS certificates,
- if HTTPS was on: the hosts file lines and the certificate the installer trusted, found by the exact
  thumbprint recorded in `.env` (Windows asks to confirm each),
- any half-unpacked Mullvad files the installer left in the temp folder.

**Your library folder is kept**, with everything in it: downloads, TV and movies. The uninstaller
prints its path. Delete it yourself if you want the space back.

Two things it cannot do for you:

1. **Revoke the VPN key.** At <https://mullvad.net/account>, open **WireGuard configuration** and
   remove the device, so it stops counting towards the account's 5.
2. **Delete the Mullvad file you downloaded** (a `.conf` or `.zip`, probably in Downloads). It holds
   the same private key.

At the end it offers to uninstall Docker Desktop too, default **No**. Say yes only if nothing else on
the computer uses Docker: removing it deletes all its containers, images and volumes, not just this
stack's. Docker Desktop's uninstaller also leaves the WSL feature switched on; if `wsl -l` still
lists `docker-desktop`, `wsl --unregister docker-desktop` removes it.

If Docker Desktop is not running, the uninstaller starts it, and switches it to Linux containers if
it is set to Windows containers; nothing is removed until it runs Linux containers. If the folder is
already gone, the uninstaller finds the stack's leftovers in Docker by the `media-stack` project
label. For scripts: `MEDIA_STACK_YES=1` skips the question (and never removes Docker Desktop), and
`MEDIA_STACK_ROOT` names a different install folder.

## How it is put together

- [docker-compose.yml](docker-compose.yml): qBittorrent, Prowlarr and FlareSolverr share the VPN
  container's network ([gluetun](https://github.com/qdm12/gluetun)), so their traffic cannot leave
  outside the tunnel. qBittorrent is also bound to the tunnel interface. Sonarr, Radarr and Jellyfin
  run beside it on fixed addresses. Images are pinned by tag and digest.
- [caddy/Caddyfile](caddy/Caddyfile): [Caddy](https://caddyserver.com) is the only container with
  ports on this computer, and every address goes through it. Each app port serves only that app, so
  Jellyfin's network port leads nowhere else. The pages without a login answer only to `localhost`,
  `127.0.0.1` and `*.localhost`, which keeps other web pages from reaching them by pointing a domain
  at this computer. [caddy/certs.sh](caddy/certs.sh) makes or checks the HTTPS certificates in a
  one-shot container.
- [configure/configure.py](configure/configure.py): writes the API keys before the apps start, then
  connects the apps through their APIs. Every run creates or updates things by name and leaves
  anything you changed in the web pages alone.
- [recyclarr](recyclarr/): the [TRaSH Guides](https://trash-guides.info) quality profiles, pinned to
  one guide revision and synced daily.
- Jackett is included but commented out; the comments in `docker-compose.yml` say how to turn it on.
- Mullvad has no port forwarding, so other peers can't connect in. Downloading works normally, but
  seeding is weaker than with an open port.

### Where updates come from

Every image is pinned (tag and digest), so an install never changes under you. Once a week
[Renovate](https://docs.renovatebot.com) opens one pull request that moves the pinned images forward
([renovate.json](renovate.json)); CI runs the whole stack on it, and also weekly on its own. After
merging, `bin/release.sh v1.2.3` tags a release. Installs from a release follow the newest release
(never a pre-release, never `main`), so that is the moment everyone's panel picks it up.

The app settings live in Docker volumes, not in the library folder. [Removing it](#removing-it)
deletes those settings; the library folder is never touched.

## Use it responsibly

- Downloading films or shows without the rights holder's permission is illegal in many countries.
  A VPN hides your connection, it does not make that legal. What you download is your
  responsibility.
- BitTorrent shares what you download with others while it runs (here: until ratio 2 or 7 days).
- Public torrent sites carry malware disguised as films. qBittorrent here refuses to download
  programs and shortcuts (`.exe`, `.lnk`, `.bat` and similar), but don't open anything that
  isn't a video file.
- Mullvad's terms of service apply to your use of the VPN.
- This software comes without any warranty; see [LICENSE](LICENSE).
