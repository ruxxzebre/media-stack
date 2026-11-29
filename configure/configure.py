"""Prepare configs before the apps start, then wire the apps together through their APIs.

`prepare` runs with no network before any app starts: it writes API keys and deployment settings
into each app's config so nothing has to be copied from a web page. `connect` runs inside the VPN
container's network once the apps are healthy and is safe to repeat: every integration is created
or updated by name, and settings made in the web pages are left alone.
"""

import configparser
import json
import os
from pathlib import Path
import secrets
import sys
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request
import xml.etree.ElementTree as ET


# Fixed addresses on the compose network (docker-compose.yml). DNS inside the VPN container goes
# through the tunnel, so the apps outside it are reached by IP, never by name.
VPN_HOST = '172.30.0.2'  # gluetun: qBittorrent, Prowlarr, FlareSolverr (and Jackett) live here
APPS = {
    # name: (address, root folder, download-client category field, config port)
    'sonarr': ('http://172.30.0.3:8989', '/data/media/tv', 'tvCategory', 8989),
    'radarr': ('http://172.30.0.4:7878', '/data/media/movies', 'movieCategory', 7878),
}
JELLYFIN = 'http://172.30.0.5:8096'
PROWLARR = 'http://127.0.0.1:9696'
QBIT = 'http://127.0.0.1:8080'
FLARESOLVERR = 'http://127.0.0.1:8191'
JACKETT_PORT = 9117
OWNER = (1000, 1000)  # PUID/PGID of the linuxserver images and recyclarr

CFG = Path('/cfg')
KEYS = Path('/keys')
DATA = Path('/data')
DATA_DIRS = ('torrents', 'media/tv', 'media/movies')
LIBRARIES = {'Movies': ('movies', '/data/media/movies'), 'Shows': ('tvshows', '/data/media/tv')}

step = 'start'


def chown(path):
    try:
        os.chown(path, *OWNER)
    except OSError:
        pass  # Windows bind mounts have no Unix owners; the apps can write there regardless


def chown_tree(root):
    chown(root)
    for parent, dirs, files in os.walk(root):
        for name in dirs + files:
            chown(os.path.join(parent, name))


def write_private(path, content):
    path.parent.mkdir(parents=True, exist_ok=True)
    fd, temporary = tempfile.mkstemp(dir=path.parent)
    try:
        with os.fdopen(fd, 'w') as stream:
            stream.write(content)
        os.replace(temporary, path)
    finally:
        if os.path.exists(temporary):
            os.unlink(temporary)
    chown(path)


def read_json(path):
    value = json.loads(path.read_text()) if path.exists() else {}
    if not isinstance(value, dict):
        raise ValueError('Configuration must be a JSON object')
    return value


def require_key(key):
    if not isinstance(key, str) or len(key) != 32 or any(c not in '0123456789abcdef' for c in key.lower()):
        raise ValueError('Existing API key is missing or invalid')
    return key


# ---------------------------------------------------------------------------------------------
# prepare


def servarr_config(path, port, update_mechanism='Docker'):
    """Write the deployment settings of a Sonarr, Radarr or Prowlarr config.xml; return its key.

    The settings the wiring depends on are written every time; the rest only into a new config, so a
    login or other change the user made in the app survives updates."""
    new = not path.exists()
    config = ET.Element('Config') if new else ET.parse(path).getroot()
    key = require_key(config.findtext('ApiKey')) if config.findtext('ApiKey') else secrets.token_hex(16)
    settings = {
        'ApiKey': key,
        'BindAddress': '*',
        'Port': str(port),
        'UrlBase': '',
        'UpdateMechanism': update_mechanism,
    }
    if new:
        # External: no login page. The pages are reachable from this computer only (Caddyfile).
        settings.update({
            'EnableSsl': 'False',
            'LaunchBrowser': 'False',
            'AuthenticationMethod': 'External',
            'AuthenticationRequired': 'DisabledForLocalAddresses',
            'UpdateAutomatically': 'False',
            'AnalyticsEnabled': 'False',
        })
    for name, value in settings.items():
        element = config.find(name)
        if element is None:
            element = ET.SubElement(config, name)
        element.text = value
    write_private(path, ET.tostring(config, encoding='unicode') + '\n')
    return key


# Written every time: the VPN binding (a safety property) and what the wiring depends on.
QBIT_SETTINGS = {
    'BitTorrent': {
        # Bind torrent traffic to the VPN interface: if the tunnel drops, torrents stop.
        'Session\\Interface': 'tun0',
        'Session\\InterfaceName': 'tun0',
    },
    'Preferences': {
        'WebUI\\Port': '8080',
        # No password from this computer or the compose network; the page is on 127.0.0.1 only.
        'WebUI\\LocalHostAuth': 'false',
        'WebUI\\AuthSubnetWhitelistEnabled': 'true',
        'WebUI\\AuthSubnetWhitelist': '127.0.0.0/8, 10.0.0.0/8, 172.16.0.0/12, 192.168.0.0/16',
        'WebUI\\HostHeaderValidation': 'false',
    },
}
# Written into a new config only; afterwards they are the user's.
QBIT_FIRST_SETTINGS = {
    'BitTorrent': {
        'Session\\DefaultSavePath': '/data/torrents/',
        'Session\\TempPathEnabled': 'false',
    },
}


def qbit_config(path):
    config = configparser.RawConfigParser(strict=False, interpolation=None, delimiters=('=',))
    config.optionxform = str  # qBittorrent keys are case-sensitive
    new = not path.exists()
    if not new:
        config.read(path, encoding='utf-8')
    merged = {section: dict(values) for section, values in QBIT_SETTINGS.items()}
    if new:
        for section, values in QBIT_FIRST_SETTINGS.items():
            merged.setdefault(section, {}).update(values)
    for section, values in merged.items():
        if not config.has_section(section):
            config.add_section(section)
        for key, value in values.items():
            config.set(section, key, value)
    path.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile('w', dir=path.parent, delete=False, encoding='utf-8') as stream:
        config.write(stream, space_around_delimiters=False)
    os.replace(stream.name, path)
    chown(path)


def jackett_config(jackett, qbit_root, plugin):
    """Only when the Jackett service is enabled: its key, FlareSolverr and the qBittorrent plugin."""
    server_path = jackett / 'Jackett/ServerConfig.json'
    server = read_json(server_path)
    key = require_key(server['APIKey']) if server.get('APIKey') else secrets.token_hex(16)
    server.update(
        APIKey=key,
        Port=JACKETT_PORT,
        AllowExternal=True,
        UpdateDisabled=True,
        FlareSolverrUrl=FLARESOLVERR,
        FlareSolverrMaxTimeout=60000,
    )
    write_private(server_path, json.dumps(server, indent=2) + '\n')

    engines = qbit_root / 'qBittorrent/nova3/engines'
    settings_path = engines / 'jackett.json'
    settings = read_json(settings_path)
    settings.setdefault('tracker_first', False)
    settings.setdefault('thread_count', 5)
    settings.update(api_key=key, url='http://127.0.0.1:%d' % JACKETT_PORT)
    write_private(settings_path, json.dumps(settings, indent=2) + '\n')
    write_private(engines / 'jackett.py', plugin.read_text())
    (engines / '__init__.py').touch(exist_ok=True)


def prepare():
    global step
    for sub in DATA_DIRS:
        path = DATA / sub
        path.mkdir(parents=True, exist_ok=True)
        chown(path)
        chown(path.parent)

    step = 'prepare qbittorrent'
    qbit_config(CFG / 'qbittorrent/qBittorrent/qBittorrent.conf')

    keys = {}
    step = 'prepare prowlarr'
    keys['prowlarr'] = servarr_config(CFG / 'prowlarr/config.xml', 9696)
    for name, (_, _, _, port) in APPS.items():
        step = 'prepare ' + name
        keys[name] = servarr_config(CFG / name / 'config.xml', port)

    jackett = CFG / 'jackett'
    if jackett.is_dir():
        step = 'prepare jackett'
        jackett_config(jackett, CFG / 'qbittorrent', Path(__file__).with_name('jackett.py'))

    step = 'prepare keys'
    KEYS.mkdir(parents=True, exist_ok=True)
    for name, key in keys.items():
        write_private(KEYS / (name + '.key'), key)
    chown(KEYS)

    for name in ('qbittorrent', 'prowlarr', 'sonarr', 'radarr', 'jackett', 'recyclarr'):
        if (CFG / name).is_dir():
            chown_tree(CFG / name)
    print('Configs prepared', flush=True)


# ---------------------------------------------------------------------------------------------
# connect


class ServarrAPI:
    def __init__(self, api_key, base, version='v1'):
        self.api_key = require_key(api_key)
        self.base = base
        self.version = version
        # Never send local requests or API keys through environment proxies.
        self.http = urllib.request.build_opener(urllib.request.ProxyHandler({}))

    def request(self, path, data=None, method=None):
        body = json.dumps(data).encode() if data is not None else None
        request = urllib.request.Request(
            self.base + '/api/' + self.version + '/' + path,
            data=body,
            method=method,
            headers={'X-Api-Key': self.api_key, 'Content-Type': 'application/json'},
        )
        with self.http.open(request, timeout=90) as response:
            raw = response.read()
            return json.loads(raw) if raw else None

    def provider(self, endpoint, implementation, name, fields, **attributes):
        """Create or update the provider called `name`; leave every other provider alone."""
        existing = [p for p in self.request(endpoint) if p['name'] == name]
        if len(existing) > 1:
            raise ValueError('Duplicate managed provider names')
        if existing:
            provider = existing[0]
            if provider['implementation'] != implementation:
                raise ValueError('Managed provider name belongs to another implementation')
        else:
            provider = next(p for p in self.request(endpoint + '/schema') if p['implementation'] == implementation)
        previous = json.dumps(provider, sort_keys=True)
        if 'tags' in attributes:
            attributes['tags'] = sorted(set(provider.get('tags', [])) | set(attributes['tags']))
        provider.update(name=name, **{k: v for k, v in attributes.items() if k in provider or k == 'tags'})
        available = {field['name']: field for field in provider['fields']}
        for field, value in fields.items():
            available[field]['value'] = value
        if existing and previous == json.dumps(provider, sort_keys=True):
            return
        if existing:
            self.request(endpoint + '/' + str(provider['id']), provider, 'PUT')
        else:
            provider.pop('id', None)
            self.request(endpoint, provider, 'POST')


def wait_for(url, deadline, headers=None):
    opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
    while True:
        try:
            with opener.open(urllib.request.Request(url, headers=headers or {}), timeout=5) as response:
                if response.status == 200:
                    return
        except (urllib.error.URLError, TimeoutError, ConnectionError):
            pass
        if time.monotonic() >= deadline:
            # Names the address (no secrets in it) so the panel and the support file say which app.
            raise RuntimeError('Timed out waiting for ' + urllib.parse.urlsplit(url).netloc)
        time.sleep(2)


# qBittorrent defaults, applied once (the first setup); after that every preference is the user's.
FIRST_PREFERENCES = {
    'queueing_enabled': True,
    'max_active_downloads': 3,
    'max_active_uploads': 25,
    'max_active_torrents': 28,
    'dont_count_slow_torrents': True,
    'announce_to_all_trackers': True,
    'reannounce_when_address_changed': True,
    # Share back, then stop: at ratio 2 or after 7 days, so seeding never fills the disk.
    'max_ratio_enabled': True,
    'max_ratio': 2,
    'max_seeding_time_enabled': True,
    'max_seeding_time': 7 * 24 * 60,
    'max_ratio_act': 0,
    # Public sites carry malware dressed as films: never download programs or shortcuts.
    'excluded_file_names_enabled': True,
    'excluded_file_names': '\n'.join(
        '*.' + ext for ext in ('exe', 'scr', 'com', 'pif', 'bat', 'cmd', 'msi', 'lnk', 'vbs', 'js', 'ps1', 'hta', 'jar')),
    # Plain file I/O rather than memory-mapped: safer on a Windows folder shared into Docker.
    'disk_io_type': 2,
}


def seed_preferences(http):
    marker = KEYS / 'qbittorrent-defaults.done'
    if marker.exists():
        return
    base = QBIT + '/api/v2/app/'
    body = urllib.parse.urlencode({'json': json.dumps(FIRST_PREFERENCES)}).encode()
    with http.open(urllib.request.Request(base + 'setPreferences', data=body), timeout=30):
        pass
    write_private(marker, 'applied\n')


# Public indexers kept present in Prowlarr, by definition name, with the tags they need. A missing
# one is added; an existing one keeps the user's settings; indexers the user adds are never
# touched. forceSave: a site that is down today must not stop setup.
# Prowlarr only calls FlareSolverr when a site answers with a challenge, so every one has the tag.
PUBLIC_INDEXERS = {
    '1337x': ['flaresolverr'],
    'Knaben': ['flaresolverr'],
    'limetorrents': ['flaresolverr'],
    'thepiratebay': ['flaresolverr'],
    'torrentdownload': ['flaresolverr'],
}


def ensure_indexers(api, tags):
    """Add each public indexer once. One the user deleted stays deleted (recorded in the keys
    volume), and no site, definition change or timeout can stop the install."""
    record_path = KEYS / 'indexers-added.json'
    present = {indexer['definitionName'] for indexer in api.request('indexer')}
    record = read_json(record_path).get('added', []) if record_path.exists() else sorted(present & set(PUBLIC_INDEXERS))
    missing = [name for name in PUBLIC_INDEXERS if name not in present and name not in record]
    if not missing:
        write_private(record_path, json.dumps({'added': sorted(set(record))}) + '\n')
        return []
    profile = min(p['id'] for p in api.request('appprofile'))
    schema = {d['definitionName']: d for d in api.request('indexer/schema')}
    added = []
    for name in missing:
        if name not in schema:
            print('Prowlarr: no definition called %s any more; skipped' % name, flush=True)
            continue
        try:
            add_indexer(api, schema[name], name, profile, tags)
            added.append(name)
            record.append(name)
        except Exception as error:  # noqa: BLE001 - one site must never fail the install
            print('Prowlarr: could not add %s (%s); the next setup tries again' % (name, type(error).__name__), flush=True)
    write_private(record_path, json.dumps({'added': sorted(set(record))}) + '\n')
    return added


def add_indexer(api, indexer, name, profile, tags):
    """Post one indexer; if its site refuses the test today, add it switched off."""
    indexer.pop('id', None)
    indexer.update(enable=True, appProfileId=profile, tags=[tags[t] for t in PUBLIC_INDEXERS[name]])
    for field in indexer.get('fields', []):
        # The page preselects the first site address; the API leaves it empty.
        if field.get('name') == 'baseUrl' and not field.get('value') and field.get('selectOptions'):
            field['value'] = field['selectOptions'][0]['value']
    try:
        api.request('indexer?forceSave=true', indexer, 'POST')
    except urllib.error.HTTPError as error:
        # Prowlarr tests an enabled indexer even with forceSave. A site that refuses today is
        # added switched off, so the user can turn it on in Prowlarr when it works again.
        print('Prowlarr: %s refused (%s); added it switched off' % (name, validation_errors(error)), flush=True)
        indexer['enable'] = False
        api.request('indexer?forceSave=true', indexer, 'POST')


def validation_errors(error):
    """The field names and messages of a Servarr 400 reply; never the submitted values (keys)."""
    try:
        body = json.loads(error.read() or b'null')
        if isinstance(body, list):
            return '; '.join('%s: %s' % (e.get('propertyName'), e.get('errorMessage')) for e in body)
        if isinstance(body, dict) and body.get('message'):
            return str(body['message'])
    except (ValueError, OSError):
        pass
    return 'HTTP %d' % error.code


def configure_prowlarr(prowlarr):
    tags = prowlarr.request('tag')
    tag = next((t for t in tags if t['label'] == 'flaresolverr'), None)
    if tag is None:
        tag = prowlarr.request('tag', {'label': 'flaresolverr'}, 'POST')
    # Prowlarr tests FlareSolverr on save, and its browser can take a minute to warm up after start.
    for attempt in range(6):
        try:
            prowlarr.provider(
                'indexerproxy',
                'FlareSolverr',
                'FlareSolverr',
                {'host': FLARESOLVERR, 'requestTimeout': 60},
                tags=[tag['id']],
            )
            break
        except (urllib.error.HTTPError, TimeoutError) as error:
            if attempt == 5:
                print('Prowlarr: FlareSolverr not ready (%s); the next setup tries again' % type(error).__name__, flush=True)
            else:
                time.sleep(15)
    prowlarr.provider(
        'downloadclient',
        'QBittorrent',
        'qBittorrent',
        {'host': '127.0.0.1', 'port': 8080, 'useSsl': False, 'urlBase': '', 'username': '', 'password': '',
         'category': 'prowlarr'},
        enable=True,
        priority=1,
    )
    try:
        added = ensure_indexers(prowlarr, {'flaresolverr': tag['id']})
    except Exception as error:  # noqa: BLE001 - indexers are extras; the rest of setup must finish
        print('Prowlarr: indexers skipped this time (%s); the next setup tries again' % type(error).__name__, flush=True)
        return
    print('Prowlarr: added indexers ' + ', '.join(added) if added else 'Prowlarr: indexers present', flush=True)


def configure_app(api, name, jellyfin_key):
    _, root, category, _ = APPS[name]
    for endpoint, settings in (
        ('config/mediamanagement', {'copyUsingHardlinks': True}),
        ('config/downloadclient', {'enableCompletedDownloadHandling': True}),
    ):
        current = api.request(endpoint)
        if any(current.get(key) != value for key, value in settings.items()):
            current.update(settings)
            api.request(endpoint + '/' + str(current['id']), current, 'PUT')
    if not any(folder['path'].rstrip('/') == root for folder in api.request('rootfolder')):
        api.request('rootfolder', {'path': root}, 'POST')
    api.provider(
        'downloadclient',
        'QBittorrent',
        'qBittorrent',
        {'host': VPN_HOST, 'port': 8080, 'useSsl': False, 'urlBase': '', 'username': '', 'password': '',
         category: name},
        enable=True,
        priority=1,
        removeCompletedDownloads=False,
        removeFailedDownloads=False,
    )
    if jellyfin_key:
        # File watching does not work on a Windows folder: tell Jellyfin about every import.
        triggers = ('onDownload', 'onUpgrade', 'onImportComplete', 'onRename', 'onSeriesDelete',
                    'onEpisodeFileDelete', 'onMovieDelete', 'onMovieFileDelete')
        host = urllib.parse.urlsplit(JELLYFIN)
        api.provider(
            'notification',
            'MediaBrowser',
            'Jellyfin',
            {'host': host.hostname, 'port': host.port, 'useSsl': False, 'apiKey': jellyfin_key,
             'notify': False, 'updateLibrary': True},
            **{trigger: True for trigger in triggers},
        )
        # That notification did not make a brand-new movie folder appear in the first Windows test
        # (nothing after 5 minutes); a library scan always does, and is cheap for a home library.
        api.provider(
            'notification',
            'Webhook',
            'Jellyfin library scan',
            {'url': JELLYFIN + '/Library/Refresh', 'method': 1, 'username': '', 'password': '',
             'headers': [{'key': 'X-Emby-Token', 'value': jellyfin_key}]},
            **{trigger: True for trigger in triggers},
        )


class Jellyfin:
    CLIENT = 'MediaBrowser Client="media-stack", Device="configure", DeviceId="media-stack-configure", Version="1.0.0"'

    def __init__(self):
        self.http = urllib.request.build_opener(urllib.request.ProxyHandler({}))
        self.token = None

    def request(self, path, data=None, method=None):
        auth = self.CLIENT + (', Token="%s"' % self.token if self.token else '')
        request = urllib.request.Request(
            JELLYFIN + path,
            data=json.dumps(data).encode() if data is not None else None,
            method=method or ('POST' if data is not None else 'GET'),
            headers={'Authorization': auth, 'Content-Type': 'application/json'},
        )
        with self.http.open(request, timeout=60) as response:
            raw = response.read()
            return json.loads(raw) if raw else None


def configure_jellyfin(user, password):
    """Finish the first-run wizard, add the libraries; return an API key for Sonarr and Radarr."""
    global step
    jf = Jellyfin()
    if not jf.request('/System/Info/Public').get('StartupWizardCompleted'):
        step = 'jellyfin wizard'
        if not password:
            raise ValueError('JELLYFIN_PASSWORD is empty')
        jf.request('/Startup/Configuration',
                   {'UICulture': 'en-US', 'MetadataCountryCode': 'US', 'PreferredMetadataLanguage': 'en'})
        jf.request('/Startup/User')
        jf.request('/Startup/User', {'Name': user, 'Password': password})
        jf.request('/Startup/RemoteAccess', {'EnableRemoteAccess': True, 'EnableAutomaticPortMapping': False})
        jf.request('/Startup/Complete', {})
        print('Jellyfin: first-run setup done, user ' + user, flush=True)

    step = 'jellyfin login'
    key_path = KEYS / 'jellyfin.key'
    if key_path.exists():
        jf.token = key_path.read_text().strip()
        try:
            jf.request('/System/Info')
        except urllib.error.HTTPError:
            jf.token = None
    if jf.token is None:
        try:
            login = jf.request('/Users/AuthenticateByName', {'Username': user, 'Pw': password})
        except urllib.error.HTTPError:
            # The user changed the password in Jellyfin: their setup wins, skip the automatic parts.
            print('Jellyfin: login with the installer password failed; libraries left as they are', flush=True)
            return None
        jf.token = login['AccessToken']
        keys = jf.request('/Auth/Keys')['Items']
        if not any(k.get('AppName') == 'media-stack' for k in keys):
            jf.request('/Auth/Keys?app=media-stack', method='POST')
            keys = jf.request('/Auth/Keys')['Items']
        jf.token = next(k['AccessToken'] for k in keys if k.get('AppName') == 'media-stack')
        write_private(key_path, jf.token)

    viewer_password = os.environ.get('JELLYFIN_VIEWER_PASSWORD', '')
    if viewer_password:
        # A non-admin account for the TV and phone, which reach Jellyfin over the local network.
        step = 'jellyfin viewer'
        viewer = os.environ.get('JELLYFIN_VIEWER_USER') or 'tv'
        if not any(u.get('Name') == viewer for u in jf.request('/Users')):
            jf.request('/Users/New', {'Name': viewer, 'Password': viewer_password})
            print('Jellyfin: added viewer account ' + viewer, flush=True)

    step = 'jellyfin libraries'
    folders = jf.request('/Library/VirtualFolders')
    present = {location.rstrip('/') for folder in folders for location in folder.get('Locations', [])}
    for name, (kind, path) in LIBRARIES.items():
        if path not in present:
            query = urllib.parse.urlencode({'name': name, 'collectionType': kind, 'paths': path, 'refreshLibrary': 'true'})
            jf.request('/Library/VirtualFolders?' + query, {'LibraryOptions': {}})
            print('Jellyfin: added library ' + name, flush=True)
    return jf.token


def connect():
    global step
    deadline = time.monotonic() + 600
    step = 'wait for apps'
    for url in (PROWLARR + '/ping', FLARESOLVERR + '/health', QBIT + '/api/v2/app/version', JELLYFIN + '/health'):
        wait_for(url, deadline)
    for base, _, _, _ in APPS.values():
        wait_for(base + '/ping', deadline)

    step = 'qbittorrent preferences'
    http = urllib.request.build_opener(urllib.request.ProxyHandler({}))
    seed_preferences(http)

    step = 'prowlarr'
    prowlarr = ServarrAPI((KEYS / 'prowlarr.key').read_text().strip(), PROWLARR)
    configure_prowlarr(prowlarr)

    step = 'jellyfin'
    jellyfin_key = configure_jellyfin(os.environ.get('JELLYFIN_USER') or 'admin', os.environ.get('JELLYFIN_PASSWORD', ''))

    for name, (base, _, _, _) in APPS.items():
        step = name
        key = (KEYS / (name + '.key')).read_text().strip()
        api = ServarrAPI(key, base, 'v3')
        configure_app(api, name, jellyfin_key)
        prowlarr.provider(
            'applications',
            name.title(),
            name.title(),
            {'prowlarrUrl': 'http://%s:9696' % VPN_HOST, 'baseUrl': base, 'apiKey': key},
            syncLevel='fullSync',
        )
        print(name.title() + ': root folder, qBittorrent, Jellyfin and Prowlarr sync configured', flush=True)

    step = 'indexer sync'
    sync_indexers(prowlarr)
    print('Setup complete', flush=True)


def sync_indexers(prowlarr):
    """Push Prowlarr's indexers to Sonarr and Radarr now (its "Sync App Indexers" button)."""
    command = prowlarr.request('command', {'name': 'ApplicationIndexerSync', 'forceSync': True}, 'POST')
    deadline = time.monotonic() + 180
    while command.get('status') not in ('completed', 'failed', 'aborted', 'cancelled', 'orphaned'):
        if time.monotonic() >= deadline:
            print('Prowlarr: indexer sync still running; it finishes in the background', flush=True)
            return
        time.sleep(2)
        command = prowlarr.request('command/%d' % command['id'])
    detail = command.get('message') or command.get('exception') or ''
    print('Prowlarr: indexer sync %s %s' % (command['status'], str(detail)[:200]), flush=True)


if __name__ == '__main__':
    try:
        if sys.argv[1:] == ['prepare']:
            prepare()
        elif sys.argv[1:] == ['connect']:
            connect()
        else:
            raise ValueError('Expected prepare or connect')
    except Exception as error:
        # Responses can contain API keys: report the step, the error class and the HTTP status only.
        status = ''
        if isinstance(error, urllib.error.HTTPError):
            status = ' HTTP %d %s: %s' % (error.code, urllib.parse.urlsplit(error.url).path, validation_errors(error))
        print('Setup failed at %s: %s%s' % (step, type(error).__name__, status), file=sys.stderr)
        sys.exit(1)
