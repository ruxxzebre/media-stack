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

It then downloads the apps, starts them, and connects them to each other. At the end it checks that
Mullvad sees the connection as coming from its VPN.

If Docker Desktop was just installed: restart the computer, open Docker Desktop once and accept its
terms, then run the same line again.

## 3. Use it

| App | Address | What for |
| --- | --- | --- |
| Jellyfin | <http://localhost:8096> | Watching. User `admin`; the password is in `%USERPROFILE%\media-stack\.env`. |
| Sonarr | <http://localhost:8989> | TV shows: **Add New**, pick a show, quality profile **WEB-1080p**. |
| Radarr | <http://localhost:7878> | Movies: **Add New**, pick a movie, quality profile **HD Bluray + WEB**. |
| Prowlarr | <http://localhost:9696> | Indexers (torrent sites). Five public ones are already added. |
| qBittorrent | <http://localhost:8080> | Downloads in progress. |

Sonarr and Radarr search through Prowlarr, send downloads to qBittorrent, and move finished files
into the library, where Jellyfin picks them up. Other devices on the same network can watch at
`http://<this computer's IP>:8096`. The other pages are reachable from this computer only and have no
login.

To add a private tracker, add it in Prowlarr and it appears in Sonarr and Radarr on its own. For a
site behind a Cloudflare check, give the indexer the `flaresolverr` tag.

## Updating, stopping, starting

- **Update:** run the install line again. Settings, the VPN file and the library are kept. To switch
  VPN servers, answer `N` when it asks about the VPN file.
- **Stop or start:** use Docker Desktop's **Containers** page (the `media-stack` group). The stack
  starts again on its own when Docker Desktop starts.

## Removing it

Open **PowerShell** and run:

```powershell
irm https://raw.githubusercontent.com/ruxxzebre/media-stack/main/uninstall.ps1 | iex
```

(Or run `uninstall.ps1` from `%USERPROFILE%\media-stack`.) It asks once, then removes:

- the containers, the network, the volumes (every app's settings, the API keys) and the app images,
- the `%USERPROFILE%\media-stack` folder, including `.env` (the Jellyfin password) and the Mullvad
  file `gluetun\wireguard\wg0.conf`,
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

If Docker Desktop is not running, start it first; nothing is removed until it is. If the folder is
already gone, the uninstaller finds the stack's leftovers in Docker by the `media-stack` project
label. For scripts: `MEDIA_STACK_YES=1` skips the question (and never removes Docker Desktop), and
`MEDIA_STACK_ROOT` names a different install folder.

## How it is put together

- [docker-compose.yml](docker-compose.yml): qBittorrent, Prowlarr and FlareSolverr share the VPN
  container's network ([gluetun](https://github.com/qdm12/gluetun)), so their traffic cannot leave
  outside the tunnel. qBittorrent is also bound to the tunnel interface. Sonarr, Radarr and Jellyfin
  run beside it on fixed addresses. Images are pinned by digest.
- [configure/configure.py](configure/configure.py): writes the API keys before the apps start, then
  connects the apps through their APIs. Every run creates or updates things by name and leaves
  anything you changed in the web pages alone.
- [recyclarr](recyclarr/): the [TRaSH Guides](https://trash-guides.info) quality profiles, pinned to
  one guide revision and synced daily.
- Jackett is included but commented out; the comments in `docker-compose.yml` say how to turn it on.
- Mullvad has no port forwarding, so other peers can't connect in. Downloading works normally, but
  seeding is weaker than with an open port.

The app settings live in Docker volumes, not in the library folder. [Removing it](#removing-it)
deletes those settings; the library folder is never touched.
