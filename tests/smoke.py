"""Checks, through the apps' APIs, that setup wired everything. Runs in the configure container."""

import sys
import urllib.parse

sys.path.insert(0, '/configure')
import configure as c  # noqa: E402

failures = []


def check(ok, what):
    print(('ok    ' if ok else 'FAIL  ') + what, flush=True)
    if not ok:
        failures.append(what)


def names(api, endpoint):
    return {p['name'] for p in api.request(endpoint)}


prowlarr = c.ServarrAPI((c.KEYS / 'prowlarr.key').read_text().strip(), c.PROWLARR)
indexers = {i['definitionName'] for i in prowlarr.request('indexer')}
check(set(c.PUBLIC_INDEXERS) <= indexers, 'Prowlarr has the public indexers')
check('FlareSolverr' in names(prowlarr, 'indexerproxy'), 'Prowlarr has the FlareSolverr proxy')
check('qBittorrent' in names(prowlarr, 'downloadclient'), 'Prowlarr has qBittorrent')
check({'Sonarr', 'Radarr'} <= names(prowlarr, 'applications'), 'Prowlarr syncs to Sonarr and Radarr')

profiles = {'sonarr': 'WEB-1080p', 'radarr': 'HD Bluray + WEB'}
for name, (base, root, _, _) in c.APPS.items():
    api = c.ServarrAPI((c.KEYS / (name + '.key')).read_text().strip(), base, 'v3')
    check(any(f['path'].rstrip('/') == root for f in api.request('rootfolder')), name + ' has root folder ' + root)
    check('qBittorrent' in names(api, 'downloadclient'), name + ' has qBittorrent')
    check('Jellyfin' in names(api, 'notification'), name + ' notifies Jellyfin')
    check('Jellyfin library scan' in names(api, 'notification'), name + ' starts a Jellyfin library scan on import')
    check(profiles[name] in names(api, 'qualityprofile'), name + ' has the recyclarr profile ' + profiles[name])
    deadline = c.time.monotonic() + 90  # Prowlarr pushes indexers in the background
    while not api.request('indexer') and c.time.monotonic() < deadline:
        c.time.sleep(3)
    check(len(api.request('indexer')) > 0, name + ' received indexers from Prowlarr')

jf = c.Jellyfin()
jf.token = (c.KEYS / 'jellyfin.key').read_text().strip()
locations = {loc.rstrip('/') for f in jf.request('/Library/VirtualFolders') for loc in f.get('Locations', [])}
check({path for _, path in c.LIBRARIES.values()} <= locations, 'Jellyfin has the Movies and Shows libraries')
users = {u['Name']: u for u in jf.request('/Users')}
check('tv' in users and not users['tv']['Policy']['IsAdministrator'], 'Jellyfin has the non-admin viewer account tv')

with c.urllib.request.urlopen(c.QBIT + '/api/v2/app/preferences') as response:
    prefs = c.json.load(response)
check(prefs.get('current_network_interface') == 'tun0', 'qBittorrent is bound to the VPN interface')
check(prefs.get('save_path', '').rstrip('/') == '/data/torrents', 'qBittorrent saves to /data/torrents')

sys.exit(1 if failures else 0)
