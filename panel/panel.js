// Media Stack panel page. Talks only to the panel server on this computer (same origin).
'use strict';

(function () {
  const byId = (id) => document.getElementById(id);
  const all = (selector) => Array.from(document.querySelectorAll(selector));
  const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));
  const calm = () => matchMedia('(prefers-reduced-motion: reduce)').matches;
  const PAGES = ['home', 'guides', 'fix', 'settings', 'remove'];
  const NOT_ANSWERING = "The panel isn't answering. If the computer just started or the panel was just updated, wait a minute and reload. Otherwise open it again from the Media Stack icon.";
  const TITLES = { 'start-docker': 'Starting Docker Desktop', reconnect: 'Reconnecting downloads', 'retry-sites': 'Retrying search sites', uninstall: 'Uninstalling', setup: 'Re-running setup', restart: 'Restarting everything', update: 'Updating' };

  const store = {
    get(key) { try { return localStorage.getItem(key); } catch (e) { return null; } },
    set(key, value) { try { localStorage.setItem(key, value); } catch (e) { /* storage blocked */ } },
  };

  // ---- Gull: moods from the Chaiky theme (stacks @chaiky/theme), drawn over /gull.svg ----------
  // Small overlays on the one mark, never a second drawing. "celebrating" is added here.
  const outline = '#685681';
  const eye = '#493A60';
  const lilac = '#AC84D5';
  const sparkleMark = /<path d="m122 39[^>]*\/>/;
  const coverSparkle = '<circle cx="124" cy="41" r="11" fill="#EDE4FA"/>';
  const closedEye = '<circle cx="60" cy="64" r="5.5" fill="#FFFCF7"/>' +
    `<path d="M55 63.5q5 4.5 10 0" stroke="${eye}" stroke-width="2.6" stroke-linecap="round"/>`;
  const twinkles = `<g class="gull-twinkle" fill="${lilac}">` +
    '<path d="m104 18 1.6 4.4 4.4 1.6-4.4 1.6-1.6 4.4-1.6-4.4-4.4-1.6 4.4-1.6Z"/>' +
    '<path d="m139 58 1.2 3.3 3.3 1.2-3.3 1.2-1.2 3.3-1.2-3.3-3.3-1.2 3.3-1.2Z"/></g>';
  const OVERLAYS = {
    happy: [false, ''],
    sleepy: [true, closedEye + `<g class="gull-z" stroke="${lilac}" stroke-width="3" stroke-linecap="round" stroke-linejoin="round">` +
      '<path d="M111 38h8l-8 9h8"/><path d="M123 20h11l-11 12h11"/></g>'],
    busy: [false, twinkles],
    hurt: [true, `<path d="m52 54 13 4" stroke="${outline}" stroke-width="3" stroke-linecap="round"/>` +
      '<path d="M127 24v14" stroke="#B03C45" stroke-width="5" stroke-linecap="round"/><circle cx="127" cy="46.5" r="3" fill="#B03C45"/>'],
    puzzled: [true, `<path d="M119 31a8 8 0 1 1 11.5 7.2c-2.6 1.3-3.5 2.8-3.5 5.3" stroke="${lilac}" stroke-width="4.5" stroke-linecap="round"/>` +
      `<circle cx="127" cy="51" r="3" fill="${lilac}"/>`],
    celebrating: [false, twinkles + `<g class="gull-twinkle" fill="${lilac}"><path d="m22 30 1.4 3.8 3.8 1.4-3.8 1.4-1.4 3.8-1.4-3.8-3.8-1.4 3.8-1.4Z"/></g>` +
      '<g class="gull-confetti" stroke-width="4" stroke-linecap="round"><path d="M28 54l5-4" stroke="#F4BE68"/>' +
      '<path d="M134 84l5 3" stroke="#F3B5C7"/><path d="M95 13l2 6" stroke="#9DD5B3"/><path d="M18 92l6 1" stroke="#ACC4F0"/></g>'],
  };
  let gullMark = '';

  function gull(mood) {
    const [clear, overlay] = OVERLAYS[mood] || OVERLAYS.happy;
    if (!gullMark) return '';
    return gullMark
      .replace('<svg ', `<svg class="gull" data-mood="${mood}" `)
      .replace('</svg>', (clear ? coverSparkle : '') + overlay + '</svg>');
  }

  function setGull(element, mood) {
    if (!element || !gullMark || element.getAttribute('data-shown') === mood) return;
    element.innerHTML = gull(mood);
    element.setAttribute('data-shown', mood);
  }

  async function loadGull() {
    try {
      const response = await fetch('/gull.svg', { cache: 'force-cache' });
      if (response.ok) gullMark = (await response.text()).trim().replace(/>\s+</g, '><');
    } catch (e) { /* the page works without the mark */ }
    all('[data-gull]').forEach((element) => setGull(element, element.getAttribute('data-gull')));
  }

  // Seasonal tints from the Chaiky theme: northern seasons, holidays 20 Dec to 7 Jan.
  function season(date) {
    const month = date.getUTCMonth() + 1;
    const day = date.getUTCDate();
    if ((month === 12 && day >= 20) || (month === 1 && day <= 7)) return 'holidays';
    if (month >= 3 && month <= 5) return 'spring';
    if (month >= 6 && month <= 8) return 'summer';
    if (month >= 9 && month <= 11) return 'autumn';
    return 'winter';
  }

  function confetti() {
    if (calm()) return;
    const box = document.createElement('div');
    box.className = 'confetti';
    box.setAttribute('aria-hidden', 'true');
    const colours = ['#ceb0f1', '#f4be68', '#f3b5c7', '#9dd5b3', '#b2bbe0', '#fae8e6'];
    for (let i = 0; i < 36; i++) {
      const piece = document.createElement('i');
      piece.style.setProperty('--x', Math.random() * 100 + 'vw');
      piece.style.setProperty('--dx', (Math.random() * 30 - 15) + 'vw');
      piece.style.setProperty('--r', (Math.random() * 720 - 360) + 'deg');
      piece.style.setProperty('--d', (1.6 + Math.random() * 1.2) + 's');
      piece.style.setProperty('--c', colours[i % colours.length]);
      piece.style.animationDelay = (Math.random() * 0.3) + 's';
      box.append(piece);
    }
    document.body.append(box);
    setTimeout(() => box.remove(), 3500);
  }

  // ---- Talking to the panel --------------------------------------------------------------------

  // The token arrives in the address fragment, which is never sent to any server. Keep it for
  // this tab only, and take it out of the address bar.
  function readToken() {
    const found = /(?:^|[#&?])t=([0-9a-f]{64})/.exec(location.hash + '&' + location.search);
    if (found) {
      try { sessionStorage.setItem('panelToken', found[1]); } catch (e) { /* kept in memory */ }
      history.replaceState(null, '', location.pathname + '#home');
      return found[1];
    }
    try { return sessionStorage.getItem('panelToken') || ''; } catch (e) { return ''; }
  }
  const token = readToken();

  class PanelError extends Error {
    constructor(message, status) { super(message); this.status = status; }
  }

  async function api(method, path, body, headers) {
    const options = { method, headers: Object.assign({ 'X-Panel-Token': token }, headers || {}), cache: 'no-store', credentials: 'omit' };
    if (body instanceof ArrayBuffer) {
      options.body = body;
      options.headers['Content-Type'] = 'application/octet-stream';
    } else if (body !== undefined) {
      options.body = JSON.stringify(body);
      options.headers['Content-Type'] = 'application/json';
    }
    let response;
    try { response = await fetch(path, options); } catch (e) { throw new PanelError(NOT_ANSWERING, 0); }
    let data = null;
    try { data = await response.json(); } catch (e) { data = null; }
    if (!response.ok) throw new PanelError((data && data.error) || ('The panel answered with error ' + response.status + '.'), response.status);
    return data;
  }

  async function waitTask(id, onLines) {
    let from = 0;
    for (;;) {
      const task = await api('GET', '/api/task?id=' + encodeURIComponent(id) + '&from=' + from);
      if (task.lines.length && onLines) onLines(task.lines);
      from = task.next;
      if (task.done) return task;
      await sleep(task.lines.length ? 300 : 1000);
    }
  }

  async function startRead(name, extra) {
    return (await api('POST', '/api/read', Object.assign({ name }, extra || {}))).task;
  }

  function setTone(element, tone) {
    element.classList.remove('tone-ok', 'tone-warn', 'tone-bad', 'tone-info');
    element.classList.add('tone-' + (tone || 'info'));
  }

  function showText(textId, nextId, text, next, tone) {
    byId(textId).textContent = text;
    setTone(byId(textId), tone);
    const nextElement = byId(nextId);
    nextElement.textContent = next ? 'What to do: ' + next : '';
    nextElement.hidden = !next;
  }

  // ---- Pages ----------------------------------------------------------------------------------

  function showPage(focus) {
    const name = PAGES.includes(location.hash.slice(1)) ? location.hash.slice(1) : 'home';
    all('[data-page]').forEach((page) => { page.hidden = page.getAttribute('data-page') !== name; });
    all('[data-nav]').forEach((link) => {
      if (link.getAttribute('data-nav') === name) link.setAttribute('aria-current', 'page');
      else link.removeAttribute('aria-current');
    });
    const page = document.querySelector('[data-page="' + name + '"]');
    document.title = page.getAttribute('data-title') + ' · Media Stack';
    if (focus) page.querySelector('h1').focus();
  }

  // ---- Onboarding -----------------------------------------------------------------------------

  const TOUR = [
    ['happy', 'Hi, welcome in! 👋', 'This is your Media Stack home. Watch, add shows and movies, and fix things from here. Nothing on this page can break your setup.'],
    ['busy', 'Add shows and movies', 'Open "Find TV shows" or "Find movies", search for a name and hit Add. It downloads on its own.'],
    ['happy', 'Watch anywhere', '"Watch" opens Jellyfin. It works on your TV and phone too.'],
    ['hurt', "When something's off", 'The line at the top tells you. Hit "Fix it": every button there says what it does, in plain words.'],
    ['celebrating', "You're all set ✨", '"Guides" has quick how-tos, and you can replay this tour from there.'],
  ];
  let tourStep = 0;

  function showTourStep(direction) {
    const [mood, title, text] = TOUR[tourStep];
    setGull(byId('tour-gull'), mood);
    byId('tour-title').textContent = title;
    byId('tour-text').textContent = text;
    byId('tour-step').textContent = 'Step ' + (tourStep + 1) + ' of ' + TOUR.length;
    byId('tour-back').hidden = tourStep === 0;
    byId('tour-next').textContent = tourStep === TOUR.length - 1 ? "Let's go" : 'Next';
    const dots = byId('tour-dots');
    dots.textContent = '';
    TOUR.forEach((_, index) => {
      const dot = document.createElement('span');
      if (index === tourStep) dot.className = 'on';
      dots.append(dot);
    });
    const body = byId('tour-body');
    body.classList.remove('in', 'back');
    void body.offsetWidth;
    if (direction) body.classList.add(direction > 0 ? 'in' : 'back');
  }

  function moveTour(direction) {
    const next = tourStep + direction;
    if (next >= TOUR.length) { closeTour(); return; }
    if (next < 0) return;
    tourStep = next;
    showTourStep(direction);
  }

  function openTour() {
    const dialog = byId('tour');
    if (typeof dialog.showModal !== 'function') return;
    tourStep = 0;
    showTourStep(0);
    if (!dialog.open) dialog.showModal();
    byId('tour-next').focus();
  }

  function closeTour() {
    store.set('mediaStackTourDone', '1');
    if (byId('tour').open) byId('tour').close();
  }

  // ---- Actions (one at a time) ----------------------------------------------------------------

  let busy = false;
  let removing = false;
  let celebrateUntil = 0;

  function setBusy(value) {
    busy = value;
    all('.act').forEach((button) => { button.disabled = value; });
    byId('uninstall-go').disabled = value || byId('uninstall-word').value !== 'REMOVE';
  }

  function openActivity(title) {
    byId('activity').hidden = false;
    byId('activity-title').textContent = title;
    byId('activity-state').hidden = false;
    byId('activity-text').textContent = 'On it. Keep this page open.';
    byId('activity-result').hidden = true;
    byId('activity-close').hidden = true;
    byId('activity-log').textContent = '';
    byId('activity-details').open = false;
    setGull(byId('activity-gull'), 'busy');
    byId('activity').scrollIntoView({ behavior: calm() ? 'auto' : 'smooth', block: 'start' });
  }

  function addActivity(lines) {
    const log = byId('activity-log');
    log.textContent += lines.join('\n') + '\n';
    log.scrollTop = log.scrollHeight;
  }

  function finishActivity(ok, message, next, celebrate) {
    byId('activity-state').hidden = true;
    byId('activity-close').hidden = false;
    setGull(byId('activity-gull'), ok ? (celebrate ? 'celebrating' : 'happy') : 'hurt');
    const result = byId('activity-result');
    result.hidden = false;
    result.textContent = '';
    setTone(result, ok ? 'ok' : 'bad');
    const headline = document.createElement('p');
    headline.className = 'headline';
    headline.textContent = ok ? (celebrate ? 'Your cozy cinema is ready ✨' : 'All done!') : "That didn't work.";
    const detail = document.createElement('p');
    detail.textContent = message;
    result.append(headline, detail);
    if (next) {
      const nextLine = document.createElement('p');
      nextLine.className = 'next';
      nextLine.textContent = 'What to do: ' + next;
      result.append(nextLine);
    }
    if (ok && celebrate) {
      confetti();
      celebrateUntil = Date.now() + 8000;
    }
  }

  async function watchAction(id, title, kind) {
    setBusy(true);
    openActivity(title);
    try {
      const task = await waitTask(id, addActivity);
      finishActivity(task.ok, task.message, task.nextStep, task.ok && ['setup', 'vpn-replace', 'logon'].includes(task.name));
      afterTask(task);
      if (task.restarting) waitForRestart();
    } catch (error) {
      if (kind === 'uninstall' && error.status === 0) {
        finishActivity(true, "This page has stopped, as it should while removing. A page listing what was kept opens when it's finished.", '');
        setGull(byId('activity-gull'), 'sleepy');
      } else {
        finishActivity(false, error.message, '');
      }
    } finally {
      if (kind !== 'uninstall') setBusy(false);
      refreshStatus();
    }
  }

  async function runAction(name, extra) {
    if (busy) return;
    if (name === 'uninstall') removing = true;
    const title = TITLES[name] || name;
    setBusy(true);
    try {
      const started = await api('POST', '/api/action', Object.assign({ name }, extra || {}));
      await watchAction(started.task, title, name);
    } catch (error) {
      removing = false;
      openActivity(title);
      finishActivity(false, error.message, '');
      setBusy(false);
    }
  }

  function afterTask(task) {
    const result = task.result;
    if (result && result.Text !== undefined && result.Ok !== undefined) showVpn(result);
    if (task.name === 'retry-sites' && result) showSites(result);
  }

  async function waitForRestart() {
    byId('activity-text').textContent = 'The panel is restarting...';
    for (let i = 0; i < 40; i++) {
      await sleep(1500);
      try { await api('GET', '/api/info'); location.reload(); return; } catch (e) { /* still restarting */ }
    }
  }

  // ---- Status ---------------------------------------------------------------------------------

  let attached = null;
  let firstChecks = false;
  let statusError = 0;
  const known = { vpn: null, sites: null, update: false };

  function addAlert(tone, text, buttonText, onClick) {
    const box = document.createElement('div');
    box.className = 'alert tone-' + tone;
    const line = document.createElement('p');
    line.textContent = text;
    box.append(line);
    if (buttonText) {
      const button = document.createElement('button');
      button.type = 'button';
      button.className = 'act small';
      button.textContent = buttonText;
      button.disabled = busy;
      button.addEventListener('click', onClick);
      box.append(button);
    }
    byId('alerts').append(box);
  }

  // Each problem the page knows about: the alerts on Fix problems, and the count on Home.
  function collectProblems(state) {
    const problems = [];
    const docker = state.docker;
    if (docker.state === 'stopped') {
      problems.push(['bad', "Docker Desktop is snoozing 💤 It isn't running, so the apps are off.", 'Start Docker Desktop', () => runAction('start-docker')]);
    } else if (docker.state === 'windows') {
      problems.push(['bad', 'Docker Desktop is set to Windows containers. The apps need Linux containers.', 'Switch it', () => runAction('start-docker')]);
    } else if (docker.state === 'missing') {
      problems.push(['bad', "Docker Desktop isn't installed. Run the install line from the instructions again; it installs Docker Desktop."]);
    } else {
      const broken = state.services.filter((service) => service.tone === 'bad');
      if (broken.length) {
        problems.push(['bad', 'Not working: ' + broken.map((service) => service.label + ' (' + service.text.toLowerCase() + ')').join(', ') + '.', 'Re-run setup', () => runAction('setup')]);
      }
    }
    if (state.stale && state.stale.length) {
      problems.push(['bad', 'Downloads lost the VPN after it restarted, so they are stuck.', 'Reconnect', () => runAction('reconnect')]);
    }
    if (state.disk && state.disk.low) {
      problems.push(['bad', 'Drive ' + state.disk.systemDrive + ' is almost full: ' + state.disk.systemFreeGb + ' GB left. Docker keeps its data there, so free some space (empty the Recycle Bin, delete big files).']);
    }
    if (known.vpn && !known.vpn.Ok && docker.state === 'linux') {
      problems.push(['bad', 'The VPN is napping — wake it up? ' + known.vpn.Text + (known.vpn.Next ? ' ' + known.vpn.Next : ''), 'Wake it up', () => runAction('setup')]);
    }
    if (known.sites && known.sites.tone === 'bad') {
      problems.push(['bad', known.sites.text, 'Retry sites', () => runAction('retry-sites')]);
    }
    if (docker.old) {
      problems.push(['warn', 'Docker Desktop ' + docker.desktop + ' is getting old. Update it in Docker Desktop, Settings, Software updates.']);
    }
    if (known.update) problems.push(['warn', 'A new version is out.', 'Update', () => runAction('update')]);
    return problems;
  }

  function showTiles(state) {
    const byName = {};
    state.services.forEach((service) => { byName[service.name] = service; });
    all('[data-service]').forEach((element) => {
      const service = byName[element.getAttribute('data-service')];
      let tone = 'info';
      let word = 'Unknown';
      if (state.docker.state !== 'linux') { tone = 'bad'; word = 'Off'; }
      else if (service) { tone = service.tone; word = service.tone === 'ok' ? 'Working' : (service.tone === 'warn' ? 'Starting' : service.text); }
      setTone(element, tone);
      element.querySelector('.word').textContent = word;
    });
  }

  function showDownloads(downloads) {
    const strip = byId('downloads-strip');
    strip.hidden = !downloads;
    if (!downloads) return;
    const cta = byId('downloads-cta');
    if (downloads.active > 0) {
      setGull(byId('downloads-gull'), 'busy');
      byId('downloads-text').textContent = downloads.active === 1 ? '1 thing downloading right now 🍿' : downloads.active + ' things downloading right now 🍿';
      cta.textContent = 'See downloads';
      cta.href = appUrl('qbittorrent');
    } else if (downloads.total > 0) {
      setGull(byId('downloads-gull'), 'happy');
      byId('downloads-text').textContent = 'All downloads finished. Time to watch?';
      cta.textContent = 'Watch';
      cta.href = appUrl('jellyfin');
    } else {
      setGull(byId('downloads-gull'), 'sleepy');
      byId('downloads-text').textContent = 'Nothing downloading — add a show!';
      cta.textContent = 'Add a show';
      cta.href = appUrl('sonarr', '/add/new');
    }
  }

  function showStatus(data) {
    if (data.action && !data.action.done && attached !== data.action.id && !busy) {
      attached = data.action.id;
      watchAction(data.action.id, data.action.title, data.action.name);
    }
    const state = data.status;
    if (!state) return;
    const problems = collectProblems(state);
    const serious = problems.filter((problem) => problem[0] === 'bad');
    const summary = byId('summary');
    const hero = byId('hero-gull');
    if (serious.length) {
      summary.textContent = "Something's off — let's fix it" + (serious.length > 1 ? ' (' + serious.length + ' things)' : '');
      setTone(summary, 'bad');
      const napping = state.docker.state === 'stopped' || (known.vpn && !known.vpn.Ok);
      setGull(hero, napping ? 'sleepy' : 'hurt');
    } else if (state.summary.tone === 'warn') {
      summary.textContent = 'Warming up… give it a minute ☕';
      setTone(summary, 'warn');
      setGull(hero, 'busy');
    } else {
      summary.textContent = 'Your cozy cinema is ready ✨';
      setTone(summary, 'ok');
      setGull(hero, Date.now() < celebrateUntil ? 'celebrating' : 'happy');
    }
    byId('summary-fix').hidden = !serious.length;
    const badge = byId('nav-badge');
    badge.hidden = !serious.length;
    badge.textContent = serious.length ? String(serious.length) : '';
    badge.setAttribute('aria-label', serious.length + (serious.length === 1 ? ' problem' : ' problems'));

    byId('alerts').textContent = '';
    setGull(byId('fix-gull'), serious.length ? 'hurt' : 'happy');
    if (!problems.length) addAlert('ok', 'Nothing to fix right now. Nice! 🎉');
    problems.forEach((problem) => addAlert.apply(null, problem));

    showTiles(state);
    if (state.docker.state !== 'linux') {
      byId('home-vpn').textContent = "off while Docker Desktop isn't running";
      setTone(byId('vpn-chip'), 'bad');
    }
    showDownloads(state.docker.state === 'linux' ? state.downloads : null);
    const list = byId('services');
    list.textContent = '';
    if (!state.services.length) {
      const item = document.createElement('li');
      item.textContent = state.docker.state === 'linux' ? 'No apps found. Hit "Re-run setup".' : 'Unknown until Docker Desktop runs.';
      list.append(item);
    }
    state.services.forEach((service) => {
      const item = document.createElement('li');
      const name = document.createElement('span');
      name.textContent = service.label;
      const value = document.createElement('span');
      value.className = 'tone-' + service.tone;
      const dot = document.createElement('span');
      dot.className = 'dot';
      dot.setAttribute('aria-hidden', 'true');
      value.append(dot, document.createTextNode(service.text));
      item.append(name, value);
      list.append(item);
    });
    byId('checked').textContent = 'Checked at ' + state.checkedAt + '.' + (state.disk && state.disk.libraryFreeGb != null ? ' Library drive: ' + state.disk.libraryFreeGb + ' GB free.' : '');
    if (state.docker.state === 'linux' && !firstChecks) {
      firstChecks = true;
      checkVpn();
      checkSites();
    }
  }

  async function refreshStatus() {
    try {
      showStatus(await api('GET', '/api/status'));
      statusError = 0;
    } catch (error) {
      if (removing) { byId('summary').textContent = 'Removing the media stack…'; setTone(byId('summary'), 'info'); return; }
      statusError++;
      if (statusError > 1 || error.status) {
        byId('summary').textContent = error.message;
        setTone(byId('summary'), 'bad');
        setGull(byId('hero-gull'), 'puzzled');
      }
    }
  }

  async function statusLoop() {
    for (;;) {
      await refreshStatus();
      await sleep(document.hidden ? 15000 : 5000);
    }
  }

  // ---- Reads ----------------------------------------------------------------------------------

  function showVpn(vpn) {
    known.vpn = vpn;
    showText('vpn-text', 'vpn-next', vpn.Text, vpn.Next, vpn.Ok ? 'ok' : 'bad');
    byId('home-vpn').textContent = vpn.Ok ? 'protected · ' + [vpn.Country, vpn.City].filter(Boolean).join(', ') : "napping 💤 (downloads are paused; see Fix problems)";
    setTone(byId('vpn-chip'), vpn.Ok ? 'ok' : 'bad');
  }

  async function checkVpn() {
    showText('vpn-text', 'vpn-next', 'Checking the VPN…', '', 'info');
    try {
      const task = await waitTask(await startRead('vpn'));
      if (task.result) showVpn(task.result);
      else showText('vpn-text', 'vpn-next', task.message, task.nextStep, 'bad');
    } catch (error) {
      showText('vpn-text', 'vpn-next', error.message, '', 'bad');
    }
  }

  function showSites(view) {
    known.sites = view;
    showText('sites-text', 'sites-next', view.text, view.next, view.tone);
  }

  async function checkSites() {
    showText('sites-text', 'sites-next', 'Checking the search sites…', '', 'info');
    try {
      const task = await waitTask(await startRead('sites'));
      if (task.result) showSites(task.result);
      else showText('sites-text', 'sites-next', task.message, task.nextStep, 'bad');
    } catch (error) {
      showText('sites-text', 'sites-next', error.message, '', 'bad');
    }
  }

  async function checkVersion() {
    try {
      const task = await waitTask(await startRead('version'));
      known.update = !!(task.result && task.result.behind);
      byId('version-text').textContent = task.message;
    } catch (error) {
      byId('version-text').textContent = "Couldn't check for a new version.";
    }
  }

  async function showLogs() {
    const output = byId('log-output');
    output.hidden = false;
    output.textContent = 'Reading…';
    const button = byId('log-show');
    button.disabled = true;
    try {
      const lines = [];
      const id = await startRead('logs', { service: byId('log-service').value, lines: Number(byId('log-lines').value) });
      const task = await waitTask(id, (more) => lines.push(...more));
      output.textContent = (lines.join('\n') || '(no lines)') + '\n\n' + task.message + (task.nextStep ? ' ' + task.nextStep : '');
      output.scrollTop = output.scrollHeight;
    } catch (error) {
      output.textContent = error.message;
    } finally {
      button.disabled = false;
    }
  }

  async function downloadBundle() {
    const button = byId('bundle');
    const text = byId('bundle-text');
    button.disabled = true;
    text.textContent = 'Collecting… this takes a few seconds.';
    try {
      const id = await startRead('bundle');
      const task = await waitTask(id);
      if (!task.ok || !task.download) throw new PanelError(task.message, 500);
      const response = await fetch('/api/bundle?id=' + encodeURIComponent(id), { headers: { 'X-Panel-Token': token }, cache: 'no-store' });
      if (!response.ok) throw new PanelError("The support file couldn't be downloaded. Try again.", response.status);
      const disposition = response.headers.get('Content-Disposition') || '';
      const name = (/filename="([^"]+)"/.exec(disposition) || [null, 'media-stack-support.txt'])[1];
      const link = document.createElement('a');
      link.href = URL.createObjectURL(await response.blob());
      link.download = name;
      document.body.append(link);
      link.click();
      link.remove();
      setTimeout(() => URL.revokeObjectURL(link.href), 10000);
      text.textContent = 'Saved as ' + name + ' in your Downloads folder. Send it to whoever helps you.';
    } catch (error) {
      text.textContent = error.message;
    } finally {
      button.disabled = false;
    }
  }

  async function openFolder(button, folder) {
    const text = byId('folder-text');
    let message;
    try {
      message = 'Opened ' + (await api('POST', '/api/open-folder', { folder })).opened + ' in File Explorer.';
    } catch (error) {
      message = error.message;
    }
    text.textContent = message;
    if (!button.closest('[data-page="settings"]')) window.alert(message);
  }

  // ---- Info -----------------------------------------------------------------------------------

  let appUrls = {};
  const appUrl = (name, path) => (appUrls[name] || '') + (path || '');

  async function loadInfo() {
    const info = await api('GET', '/api/info');
    appUrls = info.apps || {};
    all('[data-app]').forEach((link) => {
      if (appUrls[link.getAttribute('data-app')]) link.href = appUrl(link.getAttribute('data-app'), link.getAttribute('data-path'));
    });
    all('.jf-user').forEach((element) => { element.textContent = info.user; });
    all('.jf-viewer').forEach((element) => { element.textContent = info.viewer || 'tv'; });
    byId('jf-file').textContent = info.passwordFile;
    all('.reveal[data-who="admin"]').forEach((button) => { button.hidden = !info.hasPassword; });
    byId('viewer-login').hidden = !info.hasViewerPassword;
    byId('viewer-row').hidden = !info.hasViewerPassword;
    byId('auto-update').checked = info.autoUpdate !== false;
    byId('update-result').hidden = !info.updateResult;
    byId('update-result').textContent = info.updateResult ? 'Last update: ' + info.updateResult : '';
    byId('lan').hidden = !info.lan.length;
    byId('no-lan').hidden = !!info.lan.length;
    const lan = byId('lan-list');
    lan.textContent = '';
    info.lan.forEach((url) => {
      const item = document.createElement('li');
      const code = document.createElement('code');
      code.textContent = url;
      item.append(code);
      lan.append(item);
    });
    if (info.lan.length) all('.lan-address').forEach((element) => { element.textContent = info.lan[0]; });
    all('.library-path').forEach((element) => { element.textContent = info.library || '(the folder you chose at install)'; });
    byId('install-path').textContent = info.root;
    byId('un-root').textContent = info.root;
    const select = byId('log-service');
    select.textContent = '';
    info.services.forEach((service) => select.append(new Option(service.label, service.name)));
  }

  // ---- Wiring ---------------------------------------------------------------------------------

  function wire() {
    window.addEventListener('hashchange', () => showPage(true));
    all('[data-tour]').forEach((button) => button.addEventListener('click', openTour));
    byId('tour-next').addEventListener('click', () => moveTour(1));
    byId('tour-back').addEventListener('click', () => moveTour(-1));
    byId('tour-skip').addEventListener('click', closeTour);
    const dialog = byId('tour');
    dialog.addEventListener('cancel', () => store.set('mediaStackTourDone', '1'));
    dialog.addEventListener('keydown', (event) => {
      if (event.key === 'ArrowRight') moveTour(1);
      if (event.key === 'ArrowLeft') moveTour(-1);
    });
    let swipeX = null;
    dialog.addEventListener('pointerdown', (event) => { swipeX = event.clientX; });
    dialog.addEventListener('pointerup', (event) => {
      if (swipeX === null) return;
      const moved = event.clientX - swipeX;
      swipeX = null;
      if (Math.abs(moved) > 50 && event.target.tagName !== 'BUTTON') moveTour(moved < 0 ? 1 : -1);
    });

    all('[data-action]').forEach((button) => {
      button.addEventListener('click', () => {
        const question = button.getAttribute('data-confirm');
        if (question && !window.confirm(question)) return;
        runAction(button.getAttribute('data-action'));
      });
    });
    all('[data-open-folder]').forEach((button) => button.addEventListener('click', () => openFolder(button, button.getAttribute('data-open-folder'))));
    byId('vpn-check').addEventListener('click', checkVpn);
    byId('sites-retry').addEventListener('click', () => runAction('retry-sites'));
    byId('log-show').addEventListener('click', showLogs);
    byId('bundle').addEventListener('click', downloadBundle);
    byId('activity-close').addEventListener('click', () => { byId('activity').hidden = true; });

    byId('auto-update').addEventListener('change', async (event) => {
      const box = event.target;
      try {
        await api('POST', '/api/settings', { autoUpdate: box.checked });
      } catch (error) {
        box.checked = !box.checked;
        byId('version-text').textContent = error.message;
      }
    });

    all('.reveal').forEach((button) => {
      button.addEventListener('click', async () => {
        const shown = byId(button.getAttribute('data-target'));
        if (!shown.hidden) { shown.hidden = true; shown.textContent = ''; button.textContent = 'Show'; return; }
        try {
          shown.textContent = (await api('POST', '/api/reveal', { who: button.getAttribute('data-who') })).password;
          button.textContent = 'Hide';
        } catch (error) {
          shown.textContent = error.message;
        }
        shown.hidden = false;
      });
    });

    byId('vpn-form').addEventListener('submit', async (event) => {
      event.preventDefault();
      if (busy) return;
      const file = byId('vpn-file').files[0];
      if (!file) return;
      const fail = (message) => {
        openActivity('Replacing the VPN file');
        finishActivity(false, message, 'Pick the .conf or .zip file you downloaded from mullvad.net.');
      };
      if (file.size > 2 * 1024 * 1024) { fail("This file is too big to be a Mullvad file."); return; }
      setBusy(true);
      try {
        const started = await api('POST', '/api/vpn-file', await file.arrayBuffer(), { 'X-Server-Filter': byId('vpn-filter').value.trim() });
        byId('vpn-form').reset();
        await watchAction(started.task, 'Replacing the VPN file', 'vpn-replace');
      } catch (error) {
        fail(error.message);
        setBusy(false);
      }
    });

    const word = byId('uninstall-word');
    word.addEventListener('input', () => setBusy(busy));
    byId('uninstall-go').addEventListener('click', () => {
      if (word.value !== 'REMOVE') return;
      if (!window.confirm('Remove the media stack now? Your library folder stays.')) return;
      runAction('uninstall', { confirm: 'REMOVE' });
    });
  }

  async function start() {
    document.documentElement.setAttribute('data-season', season(new Date()));
    wire();
    showPage(false);
    setBusy(false);
    await loadGull();
    if (!token) {
      byId('no-token').hidden = false;
      byId('summary').textContent = 'Open this page from the Media Stack icon.';
      setTone(byId('summary'), 'bad');
      setGull(byId('hero-gull'), 'puzzled');
      all('button').forEach((button) => { button.disabled = true; });
      return;
    }
    if (!store.get('mediaStackTourDone')) openTour();
    try { await loadInfo(); } catch (error) { byId('summary').textContent = error.message; setTone(byId('summary'), 'bad'); }
    checkVersion();
    statusLoop();
  }

  start();
})();
