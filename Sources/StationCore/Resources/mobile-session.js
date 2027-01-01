    (() => {
      // The link is /m/<pairing id>#<secret>. Older links put the secret in the hash as
      // secret=<secret>, under /mobile/<id>. The page trades the secret once for a cookie
      // the Mac sets and the page's script cannot read, and the socket carries that cookie
      // from then on. So the secret is only ever held in memory until that trade, and a
      // reload or a reopened tab still gets back in.
      const pairingID = location.pathname.split('/').filter(Boolean).pop();
      const hash = location.hash.slice(1);
      let pairingSecret = hash.includes('secret=') ? new URLSearchParams(hash).get('secret')
        : hash ? decodeURIComponent(hash) : null;
      if (location.hash) history.replaceState(history.state, '', location.pathname);
      try { sessionStorage.removeItem(`code-station-pairing-${pairingID}`); } catch { /* nothing was kept */ }

      const ICONS = {
        chevLeft: '<path d="M15 5l-7 7 7 7"/>',
        plus: '<path d="M12 5v14M5 12h14"/>',
        search: '<circle cx="11" cy="11" r="6.5"/><path d="M16 16l4.5 4.5"/>',
        arrowUp: '<path d="M12 19V5M6 11l6-6 6 6"/>',
        stop: '<rect x="6.5" y="6.5" width="11" height="11" rx="2.5" fill="currentColor" stroke="none"/>',
        clip: '<path d="M21 11.5l-8.5 8.5a5.5 5.5 0 0 1-7.8-7.8l9-9a3.7 3.7 0 0 1 5.2 5.2l-9 9a1.8 1.8 0 0 1-2.6-2.6l8.3-8.3"/>',
        check: '<path d="M5 12.5l4.5 4.5L19 7.5"/>',
        x: '<path d="M6 6l12 12M18 6L6 18"/>',
        branch: '<circle cx="7" cy="5" r="2"/><circle cx="7" cy="19" r="2"/><circle cx="17" cy="8" r="2"/><path d="M7 7v10M17 10c0 5-10 2-10 7"/>',
        copy: '<rect x="9" y="9" width="11" height="11" rx="2.2"/><path d="M5 15V6a2 2 0 0 1 2-2h9"/>',
        eye: '<path d="M2 12s3.6-7 10-7 10 7 10 7-3.6 7-10 7S2 12 2 12z"/><circle cx="12" cy="12" r="3"/>',
        wifi: '<path d="M2.5 9.2a14 14 0 0 1 19 0M5.6 12.6a9.4 9.4 0 0 1 12.8 0M8.7 16a4.8 4.8 0 0 1 6.6 0"/><circle cx="12" cy="19.3" r="1" fill="currentColor" stroke="none"/>',
        wifiOff: '<path d="M3 3l18 18M8.7 16a4.8 4.8 0 0 1 6.6 0M5.6 12.6a9.4 9.4 0 0 1 4.2-2.3M2.5 9.2a14 14 0 0 1 4-2.6M10.5 5.1a14 14 0 0 1 11 4.1M14.6 10.6a9.4 9.4 0 0 1 3.8 2"/><circle cx="12" cy="19.3" r="1" fill="currentColor" stroke="none"/>',
        clock: '<circle cx="12" cy="12" r="8.5"/><path d="M12 7.5V12l3 2"/>',
        warn: '<path d="M12 4.2l8.6 15H3.4z"/><path d="M12 10v4.2M12 16.8v.4"/>',
        refresh: '<path d="M19.5 12a7.5 7.5 0 1 1-2.3-5.4"/><path d="M19.8 4.5v4.2h-4.2"/>',
        expand: '<path d="M14 4h6v6M10 20H4v-6M20 4l-7 7M4 20l7-7"/>',
        spark: '<path d="M12 3.5l1.9 5.1 5.1 1.9-5.1 1.9L12 17.5l-1.9-5.1L5 10.5l5.1-1.9z"/><path d="M18.5 16.5v4M16.5 18.5h4"/>',
        lock: '<rect x="5.5" y="11" width="13" height="9" rx="2.2"/><path d="M8.5 11V8a3.5 3.5 0 0 1 7 0v3"/>',
        moon: '<path d="M19.5 14.5A8 8 0 0 1 9.5 4.5a8 8 0 1 0 10 10z"/>',
      };
      const ic = name => `<svg class="ic" viewBox="0 0 24 24" aria-hidden="true">${ICONS[name]}</svg>`;
      const MARK = '<span class="mark" aria-hidden="true"><i></i><i></i><i></i><i></i><i></i><i></i><i></i><i></i><i></i></span>';
      // Everything the Mac or an agent wrote goes through here before it is part of any
      // markup, so no session title or command can turn into HTML on the page.
      const esc = text => String(text ?? '').replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
      const count = n => Number(n || 0).toLocaleString('en-GB');
      const plural = (n, word, many = `${word}s`) => `${n} ${n === 1 ? word : many}`;
      const reducedMotion = () => matchMedia('(prefers-reduced-motion: reduce)').matches;
      const later = (fn, ms) => setTimeout(fn, ms);

      const element = (tag, className, text) => {
        const node = document.createElement(tag);
        if (className) node.className = className;
        if (text !== undefined) node.textContent = text;
        return node;
      };

      const button = (className, text, handler) => {
        const node = element('button', className, text);
        node.type = 'button';
        node.addEventListener('click', handler);
        return node;
      };

      const find = id => document.getElementById(id);
      document.querySelectorAll('[data-ic]').forEach(node => { node.outerHTML = ic(node.dataset.ic); });
      const app = find('app');
      const home = app.querySelector('.ph-home');
      const scroller = app.querySelector('.ph-scroll');
      const sessionPage = find('session');
      const listNode = find('list');
      const deck = find('deck');
      const dock = find('dock');
      const search = find('search');
      const clearSearch = find('clear-search');
      const newButton = find('new-session');
      const top = find('top');
      const strip = find('strip');
      const chatView = find('chat');
      const changesView = find('changes');
      const designView = find('design');
      const foot = find('foot');
      const net = find('net');
      const scrim = find('scrim');
      const sheetPanel = find('sheet');
      const gate = find('gate');
      const toastNode = find('toast');
      const fileInput = find('file-input');

      let socket;
      let authenticated = false;
      let pairingEnded = false;
      let everLive = false;
      // When a code expires with no other code out, the Mac stops listening, so no
      // message can come back to say the pairing ended. After this many attempts that
      // never reach the Mac, the page says what to check, but it keeps trying in case the
      // Mac was only asleep.
      const unreachableAfter = 20;
      let failedAttempts = 0;
      let authenticationTimer;
      let reconnectTimer;
      // connecting, live, dropped, unreachable or ended.
      let linkState = 'connecting';

      // The list as the Mac last described it. The session screen reads its tiles from
      // here too, since a snapshot names its project but not its colour.
      let listing = { projects: [], host: null };
      let screen = 'list';
      let query = '';
      let showAll = false;
      // On a short screen the request card starts put away, so the list keeps its room.
      let deckOpen = innerHeight >= 600;
      let deckDenying = null;
      let deckKey = '';
      let deckHolding = false;
      // Requests answered from the card, hidden until the Mac's list catches up.
      const answered = new Set();
      // A session asked for and not yet sent, and one left and not yet closed by the Mac.
      // Lists and snapshots in flight across those moments would undo the tap.
      let opening = null;
      let closing = false;
      let wantList = false;

      let activeSessionID;
      let conversation = 'main';
      let header = {};
      let tab = 'chat';
      let ask;
      let askDown = false;
      let denying = false;
      let denialDraft = '';
      let questionAt = 0;
      let answeringAsk = null;
      const answerState = new Map();
      let queuedPrompts = [];
      let queueOpen = false;
      let changes;
      const diffs = new Map();
      const openDiffs = new Set();
      let design;
      let selectedDesignScreen;
      let designActualSize = false;
      // Set from the tap on Implement until the Mac answers, so a second tap cannot hand
      // the Design over twice.
      let handingOver = false;
      let sentPrompt = false;
      const drafts = new Map();
      const expandedTools = new Set();
      // The transcript this phone has drawn, so an update only has to carry what moved.
      const model = new Map();
      const nodes = new Map();
      let order = [];

      let sheet = null;
      let sheetReturn;
      let newDraft = { projectID: null, mode: 'chat', worktree: true, prompt: '' };
      let creating = false;

      let toastTimer;
      const toast = (message, ms = 2600) => {
        toastNode.textContent = message;
        toastNode.classList.add('on');
        clearTimeout(toastTimer);
        toastTimer = setTimeout(() => toastNode.classList.remove('on'), ms);
      };
      const showError = message => toast(message, 4500);

      // MARK: - Files sent with a prompt

      // Every file rides inside one WebSocket message as base64, and the Mac refuses a
      // message over 25 MB. Photos are shrunk first, since a full-size phone photo is
      // several megabytes and the agent reads it no better than a 2000-pixel copy.
      const draftFiles = new Map();
      const maximumUploadBytes = 18 * 1024 * 1024;
      const largestImageSide = 2000;
      let files = [];
      let preparing = 0;

      const shrinkImage = async file => {
        if (!/^image\/(jpeg|png|webp|heic|heif)$/.test(file.type)) return file;
        try {
          const bitmap = await createImageBitmap(file);
          const scale = Math.min(1, largestImageSide / Math.max(bitmap.width, bitmap.height));
          // HEIC is always converted, since the agents cannot read it.
          if (scale === 1 && file.size < 1.5 * 1024 * 1024 && !/hei[cf]$/.test(file.type)) {
            bitmap.close();
            return file;
          }
          const canvas = document.createElement('canvas');
          canvas.width = Math.round(bitmap.width * scale);
          canvas.height = Math.round(bitmap.height * scale);
          canvas.getContext('2d').drawImage(bitmap, 0, 0, canvas.width, canvas.height);
          bitmap.close();
          const blob = await new Promise(resolve => canvas.toBlob(resolve, 'image/jpeg', .85));
          if (!blob) return file;
          const name = `${file.name.replace(/\.[^.]+$/, '') || 'photo'}.jpg`;
          return new File([blob], name, { type: 'image/jpeg' });
        } catch {
          return file;
        }
      };

      const base64 = blob => new Promise((resolve, reject) => {
        const reader = new FileReader();
        reader.onload = () => resolve(String(reader.result).split(',')[1] || '');
        reader.onerror = () => reject(reader.error);
        reader.readAsDataURL(blob);
      });

      const addFiles = async picked => {
        if (!picked.length) return;
        preparing += 1;
        try {
          for (const original of picked) {
            const file = await shrinkImage(original);
            const total = files.reduce((sum, item) => sum + item.size, 0) + file.size;
            if (total > maximumUploadBytes) {
              showError(`${original.name || 'That file'} is too large to send. Files can add up to 18 MB.`);
              continue;
            }
            files.push({
              name: file.name || 'pasted-file',
              size: file.size,
              data: await base64(file),
              preview: file.type.startsWith('image/') ? URL.createObjectURL(file) : undefined,
            });
            renderFiles();
          }
        } catch {
          showError('That file could not be read.');
        } finally {
          preparing -= 1;
        }
      };

      // MARK: - Talking to the Mac

      // A command from inside a session names the session and conversation it was meant
      // for, so the Mac can refuse it if the phone has moved on. A command that names its
      // own session, such as an answer from the list, goes as it is.
      const send = command => {
        if (!authenticated || !socket || socket.readyState !== WebSocket.OPEN) {
          showError('The Mac is not connected.');
          return false;
        }
        const scoped = 'sessionID' in command ? command : { sessionID: activeSessionID, conversation, ...command };
        socket.send(JSON.stringify(scoped));
        return true;
      };

      // MARK: - Connection

      const setLink = next => {
        const before = linkState;
        linkState = next;
        app.classList.toggle('offline', next !== 'live');
        clearTimeout(net.timer);
        if (next === 'dropped') {
          net.className = 'ph-net on';
          net.innerHTML = '<span class="spin"></span><div>Reconnecting to your Mac<small>Anything you typed is still here.</small></div>';
        } else if (next === 'unreachable') {
          net.className = 'ph-net on';
          net.innerHTML = `${ic('wifiOff')}<div>Can't reach your Mac<small>Still trying</small></div><button type="button" data-act="help">Help</button>`;
          // What to check comes up once per outage, unless it would land on someone typing.
          const typing = /^(TEXTAREA|INPUT)$/.test(document.activeElement?.tagName || '');
          if (before !== 'unreachable' && !sheet && !typing) openSheet('unreachable');
        } else if (next === 'live' && (before === 'dropped' || before === 'unreachable')) {
          if (sheet === 'unreachable') closeSheet(true);
          net.className = 'ph-net on back';
          net.innerHTML = `${ic('check')}Connected again`;
          net.timer = setTimeout(() => { net.className = 'ph-net back'; }, 1500);
        } else if (next === 'ended') {
          net.className = 'ph-net';
          keepDraft();
          closeSheet(true);
          gate.hidden = false;
          gate.classList.remove('leaving');
          gate.querySelector('.mark')?.getAnimations().forEach(animation => animation.cancel());
        } else if (next !== 'live') {
          net.className = 'ph-net';
        }
        if (sheet === 'mac') renderSheet();
        if (!gate.hidden) renderGate();
        document.querySelectorAll('.ph-mac').forEach(node => node.setAttribute('aria-label',
          next === 'live' ? `Connected to ${macName()}` : 'Not connected right now'));
      };

      const macName = () => listing.host || 'Your Mac';
      const hostAddress = () => location.hostname;
      // How long a code outlives the phone leaving, when the Mac says so.
      const lifetime = () => (listing.codeLifetime > 0 ? plural(listing.codeLifetime, 'minute') : null);

      const typedDraft = () => [prompt.value, ...drafts.values(), newDraft.prompt, denialDraft].find(text => text && text.trim()) || '';

      const renderGate = () => {
        const ended = linkState === 'ended';
        gate.dataset.gate = ended ? 'ended' : 'connecting';
        const stuck = !ended && failedAttempts >= unreachableAfter;
        // Drawn again only when what it says changes, so the dots keep their rhythm across
        // every retry.
        const key = `${ended}|${stuck}|${!!typedDraft()}`;
        if (gate.dataset.key === key) return;
        gate.dataset.key = key;
        gate.innerHTML = ended ? `
          ${MARK}<h1>This code has ended</h1>
          <p>Sharing was stopped on your Mac, or the code ran out of time.</p>
          <ol class="ph-ended-steps"><li><span>On your Mac, open <b>Home</b>.</span></li><li><span>Press <b>Open on phone</b>.</span></li><li><span>Scan the new code.</span></li></ol>
          ${typedDraft() ? `<button class="pb quiet" type="button" data-act="copy-draft">${ic('copy')}Copy what I was typing</button>` : ''}
          <div class="ph-gate-foot">Nothing on your Mac was stopped. Your sessions are still running there.</div>` : `
          ${MARK}<h1>Connecting to your Mac</h1><p class="host">${esc(hostAddress())}</p>
          ${stuck ? '<button class="pb quiet" type="button" data-act="help">What to check</button>' : ''}
          <div class="ph-gate-foot">${ic('wifi')}Keep your phone and Mac on the same Wi-Fi.</div>`;
      };

      // The mark flies from the middle of the screen into the corner of the bar, and the
      // list comes up under it. A session that comes back first only needs the cover to go.
      const arrive = toList => {
        if (gate.hidden || gate.classList.contains('leaving')) return;
        const from = gate.querySelector('.mark');
        const to = home.querySelector('.ph-bar .mark');
        const calm = reducedMotion();
        if (calm) { gate.hidden = true; return; }
        gate.classList.add('leaving');
        if (toList) {
          // A finished rise has to let go of opacity, or a row could not dim while the Mac is away.
          listNode.querySelectorAll('.ph-row, .ph-sec-h').forEach(node => {
            node.classList.add('rise');
            node.addEventListener('animationend', event => { if (event.target === node) node.classList.remove('rise'); });
          });
          deck.firstElementChild?.style.setProperty('animation-delay', '.3s');
          const a = from.getBoundingClientRect();
          const b = to.getBoundingClientRect();
          from.animate([{ transform: 'none' }, {
            transform: `translate(${b.left + b.width / 2 - a.left - a.width / 2}px, ${b.top + b.height / 2 - a.top - a.height / 2}px) scale(${b.width / a.width})`,
          }], { duration: 520, easing: 'cubic-bezier(.3, 0, .2, 1)', fill: 'forwards' });
        } else {
          from.animate([{ opacity: 1 }, { opacity: 0 }], { duration: 200, easing: 'ease-out', fill: 'forwards' });
        }
        later(() => {
          gate.hidden = true;
          gate.classList.remove('leaving');
          from.getAnimations().forEach(animation => animation.cancel());
        }, 560);
      };

      // MARK: - The list

      const seconds = when => Math.max(0, (Date.now() - Date.parse(when)) / 1000);

      // How long ago something happened, in the few characters a row has room for. Drawn
      // here rather than sent, so an idle list costs nothing to keep current.
      const ago = when => {
        const s = seconds(when);
        if (!Number.isFinite(s) || s < 60) return 'Just now';
        if (s < 3600) return `${Math.floor(s / 60)} min`;
        if (s < 86400) return `${Math.floor(s / 3600)} hr`;
        if (s < 172800) return 'Yesterday';
        if (s < 604800) return `${Math.floor(s / 86400)} days`;
        return plural(Math.floor(s / 604800), 'week');
      };

      const runningFor = when => {
        const minutes = Math.max(1, Math.floor(seconds(when) / 60) || 1);
        return minutes < 60 ? `${minutes} min` : `${Math.floor(minutes / 60)} hr`;
      };

      const tile = (project, small) => `<span class="ph-tile${small ? ' sm' : ''}${project?.kind === 'workspace' ? ' stack' : ''}" style="--tint:${esc(project?.tint || '#8A8A80')};--tint-ink:${esc(project?.tintInk || 'var(--muted)')}">${esc((project?.name || '?').trim().charAt(0).toUpperCase() || '?')}</span>`;
      const delta = (added, removed) => (added || removed
        ? `<span class="ph-delta"><span class="ph-add">+${count(added)}</span><span class="ph-del">\u2212${count(removed)}</span></span>` : '');
      const branchTag = name => (name ? `<span class="ph-br">${ic('branch')}<span>${esc(name)}</span></span>` : '');
      const needsYou = row => !!row.request || row.state === 'NEEDS YOU';

      // Sessions sorted by what is happening, since "what needs me" is the question asked on
      // a phone. A search looks through every session at once, by title, project, agent and
      // branch. The rows keep the project they came from.
      const sessionGroups = (projects, query) => {
        const rows = projects.flatMap(({ sessions, ...project }) => sessions.map(session => ({ ...session, project })));
        const newest = (a, b) => (Date.parse(b.lastActivity) || 0) - (Date.parse(a.lastActivity) || 0);
        const needle = query.trim().toLocaleLowerCase();
        if (needle) {
          return { found: rows.filter(row => [row.title, row.project.name, row.agent, row.branch || '', row.workspace || '']
            .join(' ').toLocaleLowerCase().includes(needle)).sort(newest) };
        }
        const live = row => row.state === 'RUNNING' || row.state === 'WAITING';
        return {
          needs: rows.filter(needsYou).sort(newest),
          running: rows.filter(row => !needsYou(row) && live(row)).sort(newest),
          earlier: rows.filter(row => !needsYou(row) && !live(row)).sort(newest),
        };
      };

      const renderDirectory = payload => {
        listing = { ...payload, projects: payload.projects || [] };
        find('mac-name').textContent = macName();
        // The Mac's list is the truth again, so answers it has taken no longer need hiding.
        const waiting = new Set(listing.projects.flatMap(project => project.sessions).map(row => row.request?.id).filter(Boolean));
        for (const id of [...answered]) if (!waiting.has(id)) answered.delete(id);
        closing = false;
        // The sheet names a project, and the project it named may be gone.
        if (sheet === 'new' && !listing.projects.some(project => project.id === newDraft.projectID && !project.isMissing)) renderSheet();
        if (screen === 'session' && !opening) {
          showList();
          return;
        }
        renderList();
        document.title = 'Code Station';
      };

      const rowHTML = (row, index) => {
        const project = row.project;
        const state = needsYou(row) ? '<span class="ph-chip wait">Needs you</span>'
          : row.state === 'RUNNING' ? `<span class="run"><span class="ph-live" aria-hidden="true"><i></i><i></i><i></i></span>${runningFor(row.since || row.lastActivity)}</span>`
          : row.state === 'WAITING' ? '<span>Waiting</span>'
          : `<span>${ago(row.lastActivity)}</span>`;
        const kind = row.kind === 'design' ? `<span class="ph-row-kind">${ic('spark')}Design</span>`
          : row.kind === 'build' ? '<span class="ph-row-kind">Build</span>' : '';
        // A row listed under its workspace already names it, so only the branch is left to say.
        const where = project.kind === 'workspace' ? row.branch : row.branch || row.workspace;
        return `<button class="ph-row needs-mac" type="button" data-row="${esc(row.id)}" style="--i:${index}">
          ${tile(project)}
          <span class="ph-row-main"><span class="ph-row-title">${esc(row.title || 'New session')}</span>
            <span class="ph-row-meta"><span>${esc(project.name)}</span><span>${esc(row.agent)}</span>${kind}</span>
            ${where ? `<span class="ph-row-meta">${branchTag(where)}</span>` : ''}</span>
          <span class="ph-row-state">${state}${delta(row.added, row.removed)}</span></button>`;
      };

      const renderList = () => {
        const groups = sessionGroups(listing.projects, '');
        const needs = groups.needs.length;
        const running = groups.running.length;
        const title = needs ? `${needs} need${needs === 1 ? 's' : ''} you` : running ? `${running} running` : 'All quiet';
        const line = needs ? (running ? `${running} more ${running === 1 ? 'is' : 'are'} running.` : 'Nothing else is running.')
          : running ? 'Nothing needs you right now.' : 'Nothing is running.';
        const headline = find('headline');
        if (headline.textContent !== title) headline.innerHTML = `<span>${esc(title)}</span>`;
        find('headline-line').textContent = line;

        let index = 0;
        const section = (name, label, rows, more = '') => (rows.length ? `
          <section class="ph-sec ${name}"><h2 class="ph-sec-h" style="--i:${index}">${label}<b>${rows.length}</b></h2>
            <div class="ph-group">${rows.map(row => rowHTML(row, index++)).join('')}${more}</div></section>` : '');
        let html;
        if (query.trim()) {
          const found = sessionGroups(listing.projects, query).found;
          html = found.length ? section('found', 'Found', found)
            : `<div class="ph-empty"><div><b>No session matches \u201c${esc(query.trim())}\u201d</b>Try the project, the branch or a word from the title.</div><button class="pb quiet" type="button" data-act="clear-search">Clear the search</button></div>`;
        } else if (!listing.projects.length) {
          html = '<div class="ph-empty"><div><b>No projects yet</b>Add a project on your Mac and it shows up here.</div></div>';
        } else if (!needs && !running && !groups.earlier.length) {
          html = '<div class="ph-empty"><div><b>No sessions yet</b>Press New to start one.</div></div>';
        } else {
          const shown = showAll ? groups.earlier : groups.earlier.slice(0, 3);
          const more = groups.earlier.length > shown.length ? `<button class="ph-more" type="button" data-act="show-all">Show ${groups.earlier.length - shown.length} more</button>` : '';
          html = section('needs', 'Needs you', groups.needs) + section('running', 'Running', groups.running) + section('recent', 'Earlier', shown, more);
        }
        flip(listNode, () => { listNode.innerHTML = html; });
        clearSearch.hidden = !query;
        newButton.disabled = !listing.projects.some(project => !project.isMissing);
        if (!deckHolding) renderDeck();
      };

      // Rows that only changed place slide to where they went, so a session that stops
      // needing you is seen moving down to Running.
      const flip = (container, change) => {
        const before = new Map([...container.querySelectorAll('.ph-row')].map(node => [node.dataset.row, node.getBoundingClientRect().top]));
        change();
        if (!before.size || reducedMotion() || screen !== 'list') return;
        container.querySelectorAll('.ph-row').forEach(node => {
          const was = before.get(node.dataset.row);
          if (was === undefined) { node.animate([{ opacity: 0 }, { opacity: 1 }], { duration: 220 }); return; }
          const moved = was - node.getBoundingClientRect().top;
          if (Math.abs(moved) > 1) node.animate([{ transform: `translateY(${moved}px)` }, { transform: 'none' }], { duration: 380, easing: 'cubic-bezier(.2, .9, .25, 1)' });
        });
      };

      const QUICK_REASONS = ['Not now', 'Try another way', 'Explain it first'];
      const asks = () => sessionGroups(listing.projects, '').needs.filter(row => row.request && !answered.has(row.request.id));
      const toolWord = request => (request.toolName === 'Bash' ? 'command' : 'request');

      // The request at the front of the line, on a card under the thumb. More than one
      // stacks, and the edge of the next card shows above it.
      const renderDeck = next => {
        const waiting = asks();
        const row = waiting[0];
        const request = row?.request;
        const key = row ? `${request.id}|${waiting.length}|${deckDenying === request.id}|${deckOpen}` : '';
        if (key === deckKey && !next) return;
        const sameRequest = deckKey.split('|')[0] === request?.id;
        deckKey = key;
        deck.classList.toggle('more', waiting.length > 1 && deckOpen);
        if (!row) { deck.innerHTML = ''; return; }
        if (!deckOpen) {
          deck.innerHTML = `<button class="ph-deckbar" type="button" data-act="deck-open"><i></i>${waiting.length} need${waiting.length === 1 ? 's' : ''} you<span>Show</span></button>`;
          return;
        }
        const denyingHere = deckDenying === request.id;
        const body = denyingHere ? `
            <p class="ph-lead">Tell the agent why, or leave it empty.</p>
            <div class="ph-quick">${QUICK_REASONS.map(reason => `<button class="ph-pill" type="button" data-reason="${reason}">${reason}</button>`).join('')}</div>
            <textarea class="ph-area" placeholder="Add a reason" aria-label="Why you are denying this"></textarea>
            <div class="ph-actions"><button class="pb quiet" type="button" data-deck="back">Back</button><button class="pb danger needs-mac" type="button" data-deck="deny-send">Deny</button></div>`
          : request.kind === 'question' ? `
            <p class="ph-lead">${request.questions.length === 1 ? 'Has a question' : `Has ${request.questions.length} questions`}</p>
            <button class="ph-asked" type="button" data-open="${esc(row.id)}">${esc(request.questions[0]?.text || request.title)}</button>
            <div class="ph-actions"><button class="pb quiet needs-mac" type="button" data-deck="skip">Skip</button><button class="pb fill needs-mac" type="button" data-open="${esc(row.id)}">Answer</button></div>`
          : `
            <p class="ph-lead">${request.toolName === 'Bash' ? 'Wants to run a command' : `Wants to use ${esc(request.title || request.toolName)}`}</p>
            <button class="ph-subject" type="button" data-open="${esc(row.id)}"><span>${esc(request.subject || request.title)}</span></button>
            ${request.runsIn ? `<div class="ph-where">${ic('branch')}<span>Runs in ${esc(request.runsIn)}</span></div>` : ''}
            <div class="ph-actions"><button class="pb deny needs-mac" type="button" data-deck="deny">Deny</button><button class="pb fill needs-mac" type="button" data-deck="allow">Allow once</button></div>`;
        deck.innerHTML = `
          <div class="ph-deck" role="region" aria-label="Needs you">
            <button class="ph-grab" type="button" data-act="deck-close" aria-label="Put the requests away"></button>
            <div class="ph-deck-body${next ? ' next' : ''}">
              <button class="ph-deck-head" type="button" data-open="${esc(row.id)}">${tile(row.project, true)}<b>${esc(row.title)}</b>${waiting.length > 1 ? `<span class="ph-chip wait">1 of ${waiting.length}</span>` : ''}</button>
              ${body}
            </div>
          </div>`;
        if (sameRequest && !next) deck.firstElementChild.style.animation = 'none';
        if (next) {
          deck.querySelectorAll('.ph-actions .pb').forEach(node => node.classList.add('arming'));
          later(() => deck.querySelectorAll('.pb.arming').forEach(node => node.classList.remove('arming')), 600);
        }
      };

      // The answer shows on the button first. Then the card goes, and the next one drops in.
      const deckAnswer = (target, answer, reason) => {
        const row = asks()[0];
        if (!row) return;
        const command = { type: 'answerPermission', sessionID: row.id, requestID: row.request.id, answer };
        if (reason) command.prompt = reason;
        if (!send(command)) return;
        answered.add(row.request.id);
        deckHolding = true;
        target.classList.add('ok');
        target.innerHTML = ic('check');
        target.setAttribute('aria-label', 'Sent');
        deck.querySelectorAll('.pb').forEach(node => { if (node !== target) node.disabled = true; });
        const calm = reducedMotion();
        later(() => {
          const last = asks().length === 0;
          if (last) deck.firstElementChild?.classList.add('leaving');
          later(() => {
            deckHolding = false;
            deckDenying = null;
            renderList();
            if (!last) renderDeck(true);
          }, last && !calm ? 240 : 60);
        }, 420);
      };

      // MARK: - The session screen

      const projectOf = sessionID => listing.projects.find(project => project.sessions.some(row => row.id === sessionID))
        || listing.projects.find(project => project.name === header.project);

      const openRow = id => {
        const row = listing.projects.flatMap(project => project.sessions).find(candidate => candidate.id === id);
        if (!row || !send({ type: 'openSession', sessionID: id, conversation: row.conversation || 'main' })) return;
        opening = id;
        wantList = false;
        if (activeSessionID !== id) {
          // Until the Mac answers, the screen shows what the row already said.
          keepDraft();
          activeSessionID = id;
          conversation = row.conversation || 'main';
          resetSessionView();
          renderHeader({ title: row.title, project: projectOf(id)?.name || '', agent: row.agent, branch: row.branch || row.workspace,
                         state: row.state, since: row.since || row.lastActivity, isBusy: row.state === 'RUNNING', added: row.added,
                         removed: row.removed, context: null, queuedPrompts: 0, hasEarlierMessages: false });
          chatView.replaceChildren(element('div', 'ph-note', 'Opening the session'));
          restoreDraft();
        }
        showSession();
      };

      const resetSessionView = () => {
        model.clear();
        nodes.clear();
        order = [];
        queuedPrompts = [];
        queueOpen = false;
        ask = undefined;
        askDown = false;
        denying = false;
        answerState.clear();
        changes = undefined;
        diffs.clear();
        openDiffs.clear();
        design = undefined;
        selectedDesignScreen = undefined;
        handingOver = false;
        setDesignFull(false);
        tab = 'chat';
        renderChanges();
        renderDesign();
      };

      const showSession = snap => {
        if (screen !== 'session') {
          if (snap || reducedMotion()) snapNow(() => { app.dataset.screen = 'session'; });
          else app.dataset.screen = 'session';
          // The browser's back gesture returns to the list instead of leaving the page.
          if (!history.state?.session) history.pushState({ session: true }, '');
        }
        screen = 'session';
        sessionPage.classList.remove('leaving');
        home.inert = true;
        sessionPage.inert = !!sheet;
        setTab(tab, true);
      };

      const showList = () => {
        if (screen === 'list') return;
        screen = 'list';
        keepDraft();
        closeSheet(true);
        setDesignFull(false);
        if (history.state?.session) history.replaceState(null, '');
        sessionPage.classList.add('leaving');
        delete app.dataset.screen;
        later(() => { if (screen === 'list') sessionPage.classList.remove('leaving'); }, reducedMotion() ? 0 : 340);
        home.inert = !!sheet;
        sessionPage.inert = true;
        loadDesign();
        document.title = 'Code Station';
        renderList();
      };

      const leaveSession = () => {
        if (screen !== 'session') return;
        if (authenticated) send({ type: 'closeSession' });
        else wantList = true;
        closing = true;
        opening = null;
        showList();
      };

      const keepDraft = () => {
        if (!activeSessionID) return;
        drafts.set(`${activeSessionID}:${conversation}`, prompt.value);
        draftFiles.set(`${activeSessionID}:${conversation}`, files);
      };

      const restoreDraft = () => {
        prompt.value = drafts.get(`${activeSessionID}:${conversation}`) || '';
        files = draftFiles.get(`${activeSessionID}:${conversation}`) || [];
        renderFiles();
        onDraft();
      };

      const snapNow = change => {
        app.classList.add('snap');
        change();
        void app.offsetWidth;
        app.classList.remove('snap');
      };

      const renderTop = () => {
        const project = projectOf(activeSessionID) || { name: header.project };
        top.innerHTML = `<button class="ph-back" type="button" data-act="back" aria-label="Back to all sessions">${ic('chevLeft')}</button>${tile(project)}
          <div class="ph-top-copy"><h1 class="ph-top-t">${esc(header.title || 'Session')}</h1><div class="ph-top-s"><span>${esc(header.project || project.name || '')}</span>${branchTag(header.branch)}</div></div>
          <button class="ph-mac" type="button" data-act="mac" aria-label="${linkState === 'live' ? `Connected to ${esc(macName())}` : 'Not connected right now'}"><span><i class="ph-light"></i></span></button>`;
      };

      // "Running for 6 min" counts from when the turn was asked for. Drawn here rather
      // than sent, so an idle session costs nothing to keep current.
      const renderStrip = () => {
        const share = header.context === null || header.context === undefined ? null : Math.round(header.context * 100);
        const state = header.state === 'RUNNING' || (header.isBusy && header.state !== 'NEEDS YOU' && header.state !== 'WAITING')
          ? `<span class="ph-st run"><span class="ph-live" aria-hidden="true"><i></i><i></i><i></i></span><span>Running for ${runningFor(header.since)}</span></span>`
          : header.state === 'NEEDS YOU' || ask ? `<span class="ph-st wait"><span>${ask ? 'Waiting for your answer' : 'Needs you'}</span></span>`
          : header.state === 'WAITING' ? '<span class="ph-st"><span>Waiting</span></span>'
          : '<span class="ph-st"><span>Ready</span></span>';
        strip.innerHTML = `${state}${header.failure ? `<span class="ph-st fail"><span>${esc(header.failure)}</span></span>` : '<span class="gap"></span>'}
          ${header.failure ? '' : delta(header.added, header.removed)}
          ${share === null ? '' : `<span class="ph-ctx" role="img" aria-label="${share}% of the context used"><i style="--share:${share}%"></i>${share}%</span>`}`;
      };

      // Prompts sent while a turn runs wait on the Mac and go out, in order, when it ends.
      // After Stop they keep waiting, so the line only promises a time while a turn runs.
      const renderQueue = () => {
        queueSlot.hidden = !queuedPrompts.length || tab !== 'chat';
        if (!queuedPrompts.length) {
          queueSlot.replaceChildren();
          return;
        }
        const summary = element('span');
        summary.append(element('b', '', `${queuedPrompts.length} message${queuedPrompts.length === 1 ? '' : 's'} waiting`));
        if (header.isBusy) summary.append('Sent when this turn ends');
        const items = queuedPrompts.map(queued => {
          const item = element('q');
          if (queued.text) item.append(queued.text);
          if (queued.attachments?.length) item.append(element('small', '', queued.attachments.join(' \u00b7 ')));
          return item;
        });
        queueSlot.className = `ph-queued${queueOpen ? ' open' : ''}`;
        queueSlot.setAttribute('aria-expanded', String(queueOpen));
        queueSlot.replaceChildren(summary, ...items);
      };

      const renderHeader = next => {
        const wasBusy = header.isBusy;
        header = next;
        document.title = `${next.title} \u00b7 Code Station`;
        renderTop();
        renderStrip();
        renderQueue();
        renderCompose();
        // What the turn changed is only worth reading again once it has finished.
        if (wasBusy && !next.isBusy && changes) send({ type: 'readChanges' });
      };

      // MARK: - Transcript

      // The row says what ran. What it said back is a tap away, so a long result never
      // takes the conversation over. A closed row holds no output at all: a long session
      // has hundreds of calls, and keeping every result in the page is enough to make a
      // phone browser close it for using too much memory.
      const renderTool = tool => {
        const row = element('button', `ph-tool${tool.isError ? ' error' : ''}`);
        row.type = 'button';
        row.dataset.tool = tool.id;
        const glyph = tool.isRunning ? '<span class="spin"></span>' : tool.isError ? ic('x') : ic('check');
        row.innerHTML = `<span class="g">${glyph}</span><b>${esc(tool.name)}</b><span>${esc(tool.argument || '')}</span>${tool.added ? `<em>+${count(tool.added)}</em>` : ''}`;
        const said = tool.result || tool.input;
        if (!said) return [row];
        const open = expandedTools.has(tool.id);
        row.setAttribute('aria-expanded', String(open));
        const out = element('div', `ph-tool-out${open ? ' open' : ''}`);
        out.said = said;
        out.saidError = tool.isError;
        out.append(element('div'));
        if (open) fillToolOut(out);
        return [row, out];
      };

      const fillToolOut = out => {
        const inner = out.firstElementChild;
        if (!inner.firstChild) inner.append(element('pre', out.saidError ? 'error' : '', out.said));
      };

      const toggleTool = row => {
        const out = row.nextElementSibling;
        const open = !out.classList.contains('open');
        row.setAttribute('aria-expanded', String(open));
        if (open) {
          expandedTools.add(row.dataset.tool);
          fillToolOut(out);
          // The output has to be laid out closed first, or it lands open with no unfold.
          void out.offsetHeight;
          out.classList.add('open');
          return;
        }
        expandedTools.delete(row.dataset.tool);
        out.classList.remove('open');
        const empty = () => { if (!out.classList.contains('open')) out.firstElementChild.replaceChildren(); };
        if (reducedMotion()) empty();
        else out.addEventListener('transitionend', empty, { once: true });
      };

      // Fenced code stays source text on the phone, matching the transcript on the Mac.
      // The last segment may still be open while an answer streams, so an unmatched fence
      // is treated as code until its closing fence arrives.
      const fencedSegments = text => text.split('```').flatMap((part, index, parts) => {
        if (index % 2 === 0) {
          let prose = part;
          // The quote markers a fence opens on would draw as empty quote lines.
          if (index < parts.length - 1 && quoteDepth(part) > 0) {
            const lines = prose.split('\n');
            while (lines.length && /^[> \t]*$/.test(lines[lines.length - 1])) lines.pop();
            prose = lines.join('\n');
          }
          prose = prose.trim();
          return prose ? [{ kind: 'prose', text: prose }] : [];
        }

        let code = part;
        let language;
        const newline = part.indexOf('\n');
        if (newline >= 0) {
          const firstLine = part.slice(0, newline).trim();
          if (!firstLine || !firstLine.includes(' ')) {
            language = firstLine || undefined;
            code = part.slice(newline + 1);
          }
        }
        const depth = quoteDepth(parts[index - 1]);
        if (depth > 0) code = code.split('\n').map(line => unquoted(line, depth)).join('\n');
        code = code.replace(/^\n+|\n+$/g, '');
        // An empty suggestion is how a GitHub review comment asks to delete the lines.
        if (!code && (language !== 'suggestion' || index === parts.length - 1)) return [];
        return [{ kind: 'code', text: code, language }];
      });

      // A fence opened inside a quote sits on a line of bare quote markers, and every line
      // of its code starts with the same markers.
      const quoteDepth = text => {
        const line = text.slice(text.lastIndexOf('\n') + 1);
        return /^[>\s]*$/.test(line) ? (line.match(/>/g) || []).length : 0;
      };
      const unquoted = (line, depth) => {
        for (let level = 0; level < depth; level += 1) {
          const trimmed = line.replace(/^[ \t]*/, '');
          if (!trimmed.startsWith('>')) break;
          line = trimmed.slice(1);
        }
        return line.startsWith(' ') ? line.slice(1) : line;
      };

      // Inline marks are built as DOM nodes, never as HTML, so nothing an agent writes
      // can turn into markup on the page.
      const inlinePattern = /(`+)([\s\S]*?[^`])\1(?!`)|\*\*([\s\S]+?)\*\*|__([\s\S]+?)__|~~([\s\S]+?)~~|\*([^\s*](?:[\s\S]*?[^\s*])?)\*|(?<![\w])_([^\s_](?:[\s\S]*?[^\s_])?)_(?![\w])|\[([^\]\n]+)\]\(([^)\s]+)\)|(https?:\/\/[^\s<>()]*[^\s<>().,;:!?'"`])/g;

      const link = (label, href, labelNodes) => {
        if (!/^https?:\/\//i.test(href)) return document.createTextNode(label);
        const anchor = element('a', '');
        anchor.href = href;
        anchor.target = '_blank';
        anchor.rel = 'noopener noreferrer';
        anchor.append(...labelNodes);
        return anchor;
      };

      const wrapped = (tag, text) => {
        const node = element(tag, '');
        node.append(...inline(text));
        return node;
      };

      const inline = text => {
        const nodes = [];
        let last = 0;
        for (const match of text.matchAll(inlinePattern)) {
          if (match.index > last) nodes.push(document.createTextNode(text.slice(last, match.index)));
          const [, , code, strong, strongUnderscore, struck, em, emUnderscore, label, href, bare] = match;
          if (code !== undefined) {
            nodes.push(element('code', '', code.length > 2 && code.startsWith(' ') && code.endsWith(' ')
              ? code.slice(1, -1) : code));
          } else if (strong !== undefined || strongUnderscore !== undefined) {
            nodes.push(wrapped('strong', strong ?? strongUnderscore));
          } else if (struck !== undefined) nodes.push(wrapped('del', struck));
          else if (em !== undefined || emUnderscore !== undefined) nodes.push(wrapped('em', em ?? emUnderscore));
          else if (label !== undefined) nodes.push(link(label, href, inline(label)));
          else nodes.push(link(bare, bare, [document.createTextNode(bare)]));
          last = match.index + match[0].length;
        }
        if (last < text.length) nodes.push(document.createTextNode(text.slice(last)));
        return nodes;
      };

      const listItem = /^(\s*)([-*+]|\d{1,9}[.)])\s+(.*)$/;
      const isBlockStart = line => /^\s*(#{1,6}\s|>|([-*_]\s*){3,}$)/.test(line) || listItem.test(line);

      // A pipe written as \| stays inside its cell.
      const tableCells = line => {
        let row = line.trim();
        if (row.startsWith('|')) row = row.slice(1);
        if (row.endsWith('|') && !row.endsWith('\\|')) row = row.slice(0, -1);
        return row.split(/(?<!\\)\|/).map(cell => cell.trim().replace(/\\\|/g, '|'));
      };
      const tableDelimiter = /^\s*\|?\s*:?-+:?\s*(\|\s*:?-+:?\s*)*\|?\s*$/;

      // Only a header followed by a matching delimiter row opens a table, so a stray
      // pipe in a sentence stays text.
      const opensTable = (lines, index) => index + 1 < lines.length
        && lines[index].includes('|') && lines[index + 1].includes('|')
        && tableDelimiter.test(lines[index + 1])
        && tableCells(lines[index + 1]).length === tableCells(lines[index]).length;

      const table = (header, alignments, rows) => {
        const row = (tag, cells) => {
          const node = element('tr', '');
          alignments.forEach((alignment, column) => {
            const cell = wrapped(tag, cells[column] ?? '');
            if (alignment) cell.className = `align-${alignment}`;
            node.append(cell);
          });
          return node;
        };
        const head = element('thead', '');
        head.append(row('th', header));
        const grid = element('table', '');
        grid.append(head);
        if (rows.length) {
          const body = element('tbody', '');
          body.append(...rows.map(cells => row('td', cells)));
          grid.append(body);
        }
        // A phone is narrower than most tables, so the table scrolls sideways on its own
        // instead of squeezing every cell down to a word per line.
        const scroller = element('div', 'prose-table');
        scroller.append(grid);
        return scroller;
      };

      // Block marks a chat answer uses: headings, lists, quotes, rules and paragraphs.
      // A nested list follows its indent, so a sub-point sits inside its parent item.
      const markdownBlocks = text => {
        const blocks = [];
        const lines = text.split('\n');
        let index = 0;
        while (index < lines.length) {
          const line = lines[index];
          if (!line.trim()) {
            index += 1;
            continue;
          }
          if (opensTable(lines, index)) {
            const header = tableCells(line);
            const alignments = tableCells(lines[index + 1]).map(cell => {
              if (cell.startsWith(':') && cell.endsWith(':')) return 'center';
              if (cell.endsWith(':')) return 'right';
              return cell.startsWith(':') ? 'left' : null;
            });
            index += 2;
            const rows = [];
            while (index < lines.length && lines[index].trim() && !isBlockStart(lines[index])) {
              rows.push(tableCells(lines[index]));
              index += 1;
            }
            blocks.push(table(header, alignments, rows));
            continue;
          }
          const heading = line.match(/^\s*(#{1,6})\s+(.*?)\s*#*\s*$/);
          if (heading) {
            blocks.push(wrapped(`h${Math.min(heading[1].length + 2, 6)}`, heading[2]));
            index += 1;
            continue;
          }
          if (/^\s*([-*_]\s*){3,}$/.test(line)) {
            blocks.push(element('hr', ''));
            index += 1;
            continue;
          }
          if (/^\s*>/.test(line)) {
            const quoted = [];
            while (index < lines.length && /^\s*>/.test(lines[index])) {
              quoted.push(lines[index].replace(/^\s*> ?/, ''));
              index += 1;
            }
            const quote = element('blockquote', '');
            quote.append(...markdownBlocks(quoted.join('\n')));
            blocks.push(quote);
            continue;
          }
          if (listItem.test(line)) {
            const items = [];
            // Indented text after a blank line is a paragraph of the nearest item it sits
            // inside, so it lines up with that item's text instead of leaving the list.
            const owner = current => {
              const indent = current.match(/^\s*/)[0].length;
              if (indent < 2 || isBlockStart(current)) return null;
              return items.findLast(item => !item.paragraph && item.indent < indent) ?? null;
            };
            let afterBlank = false;
            while (index < lines.length) {
              const current = lines[index];
              const match = current.match(listItem);
              if (match) {
                const first = items[0];
                if (first && match[1].length <= first.indent
                  && /\d/.test(match[2]) !== /\d/.test(first.marker)) break;
                items.push({ indent: match[1].length, marker: match[2], lines: [match[3]] });
                afterBlank = false;
              } else if (!current.trim()) {
                const next = lines.slice(index + 1).find(next => next.trim());
                if (!next || !(listItem.test(next) || owner(next))) break;
                afterBlank = true;
              } else if (afterBlank && owner(current)) {
                items.push({ indent: owner(current).indent, paragraph: true, lines: [current.trim()] });
                afterBlank = false;
              } else if (!afterBlank && items.length && /^\s/.test(current) && !isBlockStart(current)) {
                items[items.length - 1].lines.push(current.trim());
              } else break;
              index += 1;
            }
            blocks.push(list(items));
            continue;
          }
          const paragraph = [];
          while (index < lines.length && lines[index].trim()
            && (!paragraph.length || !(isBlockStart(lines[index]) || opensTable(lines, index)))) {
            paragraph.push(lines[index].trim());
            index += 1;
          }
          blocks.push(wrapped('p', paragraph.join('\n')));
        }
        return blocks;
      };

      const list = items => {
        const ordered = /\d/.test(items[0].marker);
        const node = element(ordered ? 'ol' : 'ul', '');
        if (ordered && parseInt(items[0].marker, 10) !== 1) node.start = parseInt(items[0].marker, 10);
        const base = items[0].indent;
        let index = 0;
        let entry = null;
        while (index < items.length) {
          const item = items[index];
          index += 1;
          if (item.paragraph) {
            entry.append(wrapped('p', item.lines.join('\n')));
            continue;
          }
          entry = wrapped('li', item.lines.join('\n'));
          const children = [];
          while (index < items.length && items[index].indent > base) {
            children.push(items[index]);
            index += 1;
          }
          if (children.length) entry.append(list(children));
          node.append(entry);
        }
        return node;
      };

      const renderProse = (text, showCursor) => {
        const prose = element('div', 'ph-prose');
        for (const segment of fencedSegments(text)) {
          if (segment.kind === 'prose') {
            prose.append(...markdownBlocks(segment.text));
            continue;
          }
          const code = element('div', 'prose-code');
          if (segment.language) code.append(element('div', 'code-language', segment.language));
          code.append(segment.language === 'suggestion' && !segment.text
            ? element('div', 'code-deletion', 'Deletes the commented lines')
            : element('pre', '', segment.text));
          prose.append(code);
        }
        if (showCursor) {
          // The cursor trails the last words written, so it goes inside the deepest
          // closing block rather than on a line of its own below it.
          let tail = prose;
          while (tail.lastElementChild && /^(P|H\d|UL|OL|LI|BLOCKQUOTE)$/.test(tail.lastElementChild.tagName)) {
            tail = tail.lastElementChild;
          }
          tail.append(element('span', 'ph-cursor'));
        }
        return prose;
      };

      // A person's turn is one tinted bubble. The agent's is plain prose with its calls as
      // rows of their own, which is the same shape the Mac draws.
      const renderMessage = (message, isLast) => {
        const role = message.role === 'user' ? 'user' : message.role === 'assistant' ? 'agent' : 'system';
        const wrapper = element('article', `ph-msg ${role}`);
        if (role === 'user') {
          if (message.text) wrapper.append(element('div', `ph-bubble${message.fresh ? ' fresh' : ''}`, message.text));
          message.fresh = false;
        } else {
          const blocks = message.blocks?.length ? message.blocks : message.text ? [{ kind: 'prose', text: message.text }] : [];
          let lastProse = -1;
          for (let index = blocks.length - 1; index >= 0; index--) {
            if (blocks[index].kind === 'prose') {
              lastProse = index;
              break;
            }
          }
          for (const [index, block] of blocks.entries()) {
            if (block.kind === 'prose') {
              wrapper.append(renderProse(block.text || '', isLast && header.state === 'RUNNING' && index === lastProse));
            } else if (block.kind === 'thinking') {
              wrapper.append(element('div', 'ph-thinking', block.text || ''));
            } else if (block.kind === 'tools' && block.tools?.length) {
              const card = element('div', 'ph-tools');
              for (const tool of block.tools) card.append(...renderTool(tool));
              wrapper.append(card);
            }
          }
        }
        for (const attachment of message.attachments || []) {
          const chip = element('span', 'ph-attachment');
          chip.innerHTML = ic('clip');
          chip.append(attachment);
          wrapper.append(chip);
        }
        return wrapper;
      };

      const atBottom = () => chatView.scrollHeight - chatView.scrollTop - chatView.clientHeight < 160;

      const keepAtBottom = wasAtBottom => {
        if (wasAtBottom) requestAnimationFrame(() => { chatView.scrollTop = chatView.scrollHeight; });
      };

      // The order the Mac sent is the authority on layout. Moving nodes that already exist
      // keeps whatever the reader had opened or scrolled inside them.
      const place = () => {
        const wanted = new Set(order);
        for (const id of [...nodes.keys()]) {
          if (!wanted.has(id)) {
            nodes.get(id).remove();
            nodes.delete(id);
          }
        }
        for (const id of [...model.keys()]) if (!wanted.has(id)) model.delete(id);
        const rows = order.map((id, index) => {
          let node = nodes.get(id);
          if (!node) {
            node = renderMessage(model.get(id), index === order.length - 1);
            nodes.set(id, node);
          }
          return node;
        });
        if (header.hasEarlierMessages) rows.unshift(element('div', 'ph-note', 'Earlier messages are on your Mac'));
        if (!rows.length) {
          const empty = element('div', 'ph-empty');
          empty.innerHTML = '<div><b>Nothing here yet</b>Say what this session should do.</div>';
          rows.push(empty);
        }
        chatView.replaceChildren(...rows);
      };

      const redrawMessage = id => {
        const existing = nodes.get(id);
        const fresh = renderMessage(model.get(id), order[order.length - 1] === id);
        nodes.set(id, fresh);
        if (existing && existing.parentNode) {
          existing.replaceWith(fresh);
          return true;
        }
        return false;
      };

      const applySnapshot = snapshot => {
        // A snapshot is also the answer to "start a session": it lands on the new one.
        if (sheet === 'new') {
          creating = false;
          newDraft.prompt = '';
          closeSheet(true);
        }
        const arriving = !gate.hidden;
        opening = null;
        closing = false;
        const sameSession = activeSessionID === snapshot.sessionID;
        const nextConversation = snapshot.conversation || 'main';
        if (!sameSession || conversation !== nextConversation) {
          keepDraft();
          if (!sameSession) resetSessionView();
          activeSessionID = snapshot.sessionID;
          conversation = nextConversation;
          tab = 'chat';
          restoreDraft();
        }
        queuedPrompts = snapshot.queued || [];
        model.clear();
        nodes.clear();
        order = snapshot.messages.map(message => message.id);
        for (const message of snapshot.messages) model.set(message.id, message);
        renderAsk(snapshot.permission, true);
        renderHeader(snapshot.header);
        place();
        showSession(arriving);
        renderFoot();
        keepAtBottom(true);
        if (!changes && authenticated) send({ type: 'readChanges' });
      };

      const applyUpdate = update => {
        const wasAtBottom = atBottom();
        const wasRunning = header.state === 'RUNNING';
        const queueChanged = update.queued !== undefined;
        if (queueChanged) queuedPrompts = update.queued || [];
        if (update.header) renderHeader(update.header);
        else if (queueChanged) renderQueue();
        let restructured = false;
        if (update.order) {
          order = update.order;
          restructured = true;
        }
        // The cursor rides the last answer, so a turn starting or ending has to redraw it
        // even when the transcript itself did not move.
        if (!restructured && wasRunning !== (header.state === 'RUNNING') && order.length) {
          redrawMessage(order[order.length - 1]);
        }

        const redraw = new Set();
        const appended = new Set();
        for (const change of update.changed || []) {
          if (change.kind === 'full') {
            const isNew = !model.has(change.id);
            model.set(change.id, {
              id: change.id,
              role: change.role,
              date: change.date,
              text: change.text || '',
              attachments: change.attachments || [],
              blocks: change.blocks || [],
              // Only a message this phone just sent rises from the field.
              fresh: isNew && change.role === 'user' && sentPrompt,
            });
            if (isNew && change.role === 'user') sentPrompt = false;
            redraw.add(change.id);
            continue;
          }
          const message = model.get(change.id);
          // A patch for a message this phone never drew means the two views have drifted
          // apart, and only the Mac can say what the truth is.
          if (!message) {
            send({ type: 'resync' });
            return;
          }
          if (change.textAppend) {
            message.text += change.textAppend;
            const prose = [...message.blocks].reverse().find(block => block.kind === 'prose');
            if (!prose) {
              send({ type: 'resync' });
              return;
            }
            prose.text = (prose.text || '') + change.textAppend;
          }
          for (const tool of change.tools || []) {
            const block = message.blocks.find(candidate =>
              candidate.kind === 'tools'
                && (candidate.tools || []).some(existing => existing.id === tool.id));
            if (!block) {
              send({ type: 'resync' });
              return;
            }
            const at = block.tools.findIndex(existing => existing.id === tool.id);
            block.tools[at] = tool;
            redraw.add(change.id);
          }
          if (change.textAppend && !redraw.has(change.id)) {
            appended.add(change.id);
          }
        }

        for (const id of redraw) if (!redrawMessage(id)) restructured = true;
        if (restructured) place();

        // Only the prose that grew is rebuilt, which keeps a long answer from rebuilding
        // its whole message, tool rows and all, on every chunk that arrives. A chunk can
        // close a mark opened in an earlier one, so the prose is parsed again as a whole.
        for (const id of appended) {
          const node = nodes.get(id);
          if (!node) continue;
          const proseBlocks = node.querySelectorAll('.ph-prose');
          const prose = proseBlocks[proseBlocks.length - 1];
          if (prose) {
            const block = [...(model.get(id)?.blocks || [])].reverse()
              .find(candidate => candidate.kind === 'prose');
            prose.replaceWith(renderProse(block?.text || '', !!prose.querySelector('.ph-cursor')));
            continue;
          }
          redrawMessage(id);
        }

        if (update.permissionCleared) renderAsk(undefined);
        else if (update.permission) renderAsk(update.permission);
        keepAtBottom(wasAtBottom);
      };

      // MARK: - The foot: the switch and the message row

      foot.innerHTML = `
        <button class="ph-queued" type="button" data-act="queue" hidden></button>
        <div id="askbar"></div>
        <div class="ph-seg" role="group" aria-label="Views"><span class="ph-seg-thumb"></span>
          <button type="button" data-tab="chat" aria-pressed="true">Chat</button>
          <button type="button" data-tab="changes" aria-pressed="false">Changes<small id="changes-count"></small></button>
          <button type="button" data-tab="design" aria-pressed="false">Design<i id="design-dot" hidden></i></button></div>
        <div class="ph-files" id="files" aria-label="Files to send" hidden></div>
        <form class="ph-compose" id="compose">
          <div class="ph-field"><button class="ph-attach needs-mac" type="button" data-act="attach" aria-label="Attach a file or photo">${ic('clip')}</button>
            <textarea id="prompt" rows="1" maxlength="100000" placeholder="Message this session" aria-label="Message this session" enterkeyhint="send"></textarea></div>
          <button class="ph-stop needs-mac" type="button" data-act="stop" aria-label="Stop this turn" tabindex="-1">${ic('stop')}</button>
          <button class="ph-send needs-mac" type="submit" aria-label="Send" disabled>${ic('arrowUp')}</button>
        </form>
        <div class="ph-context" id="context" hidden></div>`;
      const queueSlot = foot.querySelector('.ph-queued');
      const askbar = find('askbar');
      const seg = foot.querySelector('.ph-seg');
      const filesRow = find('files');
      const compose = find('compose');
      const prompt = find('prompt');
      const stopButton = compose.querySelector('.ph-stop');
      const sendButton = compose.querySelector('.ph-send');
      const contextRow = find('context');
      const TABS = ['chat', 'changes', 'design'];

      const renderFiles = () => {
        filesRow.replaceChildren(...files.map(file => {
          const chip = element('div', 'ph-file-chip');
          if (file.preview) {
            const image = element('img');
            image.src = file.preview;
            image.alt = '';
            chip.append(image);
          } else {
            chip.append(element('span', 'file-mark', (file.name.split('.').pop() || 'file').slice(0, 4).toUpperCase()));
          }
          chip.append(element('span', '', file.name));
          const remove = button('', '', () => {
            if (file.preview) URL.revokeObjectURL(file.preview);
            files = files.filter(item => item !== file);
            renderFiles();
          });
          remove.innerHTML = ic('x');
          remove.setAttribute('aria-label', `Remove ${file.name}`);
          chip.append(remove);
          return chip;
        }));
        filesRow.hidden = !files.length || tab !== 'chat';
        onDraft();
      };

      // The row shows only the buttons that can be used: the paperclip while the field is
      // empty, Stop while a turn runs, and Send when there is something to send or nothing
      // is running.
      const onDraft = () => {
        prompt.style.height = '48px';
        prompt.style.height = `${Math.min(132, Math.max(48, prompt.scrollHeight))}px`;
        const ready = !!prompt.value.trim() || files.length > 0;
        sendButton.disabled = !ready;
        compose.classList.toggle('typed', !!prompt.value);
        compose.classList.toggle('ready', ready);
      };

      const renderCompose = () => {
        const running = !!header.isBusy;
        compose.classList.toggle('running', running);
        stopButton.tabIndex = running ? 0 : -1;
        const where = conversation === 'design' ? 'Message the design agent' : 'Message this session';
        prompt.placeholder = running ? 'Send after this turn' : where;
        prompt.setAttribute('aria-label', where);
        onDraft();
      };

      const renderAskbar = () => {
        if (ask && askDown) {
          askbar.innerHTML = `<button class="ph-askbar" type="button" data-act="ask-open"><i></i>${ask.kind === 'question' ? 'A question is waiting' : 'A request is waiting'}<span>Answer</span></button>`;
        } else if (conversation === 'design' && tab === 'chat') {
          askbar.innerHTML = `<button class="ph-convo needs-mac" type="button" data-act="main-chat">${ic('spark')}Talking to the design agent<span>Back to the chat</span></button>`;
        } else askbar.innerHTML = '';
        askbar.hidden = !askbar.firstElementChild;
      };

      const renderContext = () => {
        if (tab === 'changes') {
          const many = changes?.files?.length;
          contextRow.innerHTML = `<p>${many ? 'Tap a file to see what changed.' : 'Nothing to look at yet.'}</p><button class="pb quiet needs-mac" type="button" data-act="refresh">${ic('refresh')}Refresh</button>`;
        } else if (tab === 'design') {
          const status = design?.designState === 'working' ? 'Updating the design.'
            : design?.designState === 'needsYou' ? 'The design is waiting for your answer.'
            : design?.handedOff ? `Building from ${esc(design.handedOff)}.`
            : design?.build === 'current' ? 'The build is up to date.'
            : selectedScreen() ? 'Design ready. Try it here.' : '';
          const build = design?.build === 'implement' || design?.build === 'update'
            ? `<button class="pb fill needs-mac" type="button" data-act="implement"${design.designState ? ' disabled' : ''}>${handingOver ? '<span class="spin"></span>Starting' : design.build === 'update' ? 'Update build' : 'Implement'}</button>` : '';
          contextRow.innerHTML = `<p>${status}</p>${build}`;
        }
      };

      const renderFoot = () => {
        renderQueue();
        renderAskbar();
        renderCompose();
        const many = changes?.files?.length;
        find('changes-count').textContent = many ? String(many) : '';
        const dot = find('design-dot');
        dot.hidden = !(design?.screens?.length || design?.designState);
        dot.className = design?.designState === 'needsYou' ? 'wait' : '';
        seg.querySelector('[data-tab="design"]').setAttribute('aria-label',
          design?.designState === 'needsYou' ? 'Design, waiting for your answer' : design?.designState === 'working' ? 'Design, working' : 'Design');
        renderContext();
      };

      const setTab = (next, quiet) => {
        const changed = tab !== next;
        tab = next;
        const at = TABS.indexOf(next);
        [chatView, changesView, designView].forEach((view, index) => {
          view.style.transform = index === at ? 'none' : `translateX(${(index - at) * 100}%)`;
          view.style.opacity = index === at ? '1' : '0';
          view.inert = index !== at;
        });
        seg.style.setProperty('--at', at);
        seg.querySelectorAll('[data-tab]').forEach(node => node.setAttribute('aria-pressed', String(node.dataset.tab === next)));
        compose.hidden = next !== 'chat';
        filesRow.hidden = next !== 'chat' || !files.length;
        contextRow.hidden = next === 'chat';
        renderFoot();
        if (changed && !quiet && next === 'changes' && authenticated) send({ type: 'readChanges' });
        loadDesign();
        if (next === 'design') requestAnimationFrame(fitDesign);
      };

      // MARK: - Changes

      const applyChanges = payload => {
        changes = payload;
        diffs.clear();
        const still = new Set((payload.files || []).map(file => file.path));
        for (const path of [...openDiffs]) {
          if (still.has(path)) send({ type: 'readDiff', path });
          else openDiffs.delete(path);
        }
        renderChanges();
        renderFoot();
      };

      const diffHTML = path => {
        const file = changes?.files?.find(candidate => candidate.path === path);
        if (file?.isBinary) return `<p class="ph-diff-note">${ic('warn')}This is a binary file. Open it on your Mac.</p>`;
        const diff = diffs.get(path);
        if (!diff) return '<p class="ph-diff-note"><span class="spin"></span>Reading the file</p>';
        const lines = diff.lines || [];
        const rows = lines.length ? `<div class="ph-diff-scroll">${lines.map(line => `<div class="${esc(line.kind)}">${esc(line.text) || ' '}</div>`).join('')}</div>` : '';
        const note = diff.truncated ? 'This file is too long to show on the phone. Open it on your Mac.'
          : diff.note || (lines.length ? '' : 'Nothing to show for this file.');
        return rows + (note ? `<p class="ph-diff-note">${esc(note)}</p>` : '');
      };

      const applyDiff = payload => {
        diffs.set(payload.path, payload);
        const wrap = [...changesView.querySelectorAll('.ph-file-wrap')].find(node => node.dataset.path === payload.path);
        if (wrap) wrap.querySelector('.ph-diff > div').innerHTML = diffHTML(payload.path);
      };

      const renderChanges = () => {
        if (!changes) {
          changesView.innerHTML = '<div class="ph-empty" style="padding-top:90px"><span class="spin" aria-hidden="true"></span><div>Reading what changed</div></div>';
          return;
        }
        const changed = changes.files || [];
        if (!changed.length) {
          changesView.innerHTML = changes.note
            ? `<div class="ph-empty" style="padding-top:90px"><div><b>Nothing to show</b>${esc(changes.note)}</div></div>`
            : '<div class="ph-empty" style="padding-top:90px"><div><b>No changes yet</b>Files the agent edits show up here, with what changed in each.</div></div>';
          return;
        }
        const added = changed.reduce((sum, file) => sum + (file.added || 0), 0);
        const removed = changed.reduce((sum, file) => sum + (file.removed || 0), 0);
        changesView.innerHTML = `
          <div class="ph-ch-head">${plural(changed.length, 'file')} changed${delta(added, removed)}</div>
          <div class="ph-group">${changed.map(file => {
            const cut = file.path.lastIndexOf('/');
            const open = openDiffs.has(file.path);
            const moved = file.originalPath && file.originalPath !== file.path ? `from ${file.originalPath}` : file.path.slice(0, cut + 1);
            return `<div class="ph-file-wrap" data-path="${esc(file.path)}"><button class="ph-file" type="button" aria-expanded="${open}">
                <span class="s ${esc(file.status)}">${esc(file.status)}</span>
                <span style="min-width:0"><b>${esc(file.path.slice(cut + 1))}</b><small>${esc(moved)}</small></span>
                <span class="ph-delta">${file.added ? `<span class="ph-add">+${count(file.added)}</span>` : ''}${file.removed ? `<span class="ph-del">\u2212${count(file.removed)}</span>` : ''}</span></button>
              <div class="ph-diff${open ? ' open' : ''}"><div>${open ? diffHTML(file.path) : ''}</div></div></div>`;
          }).join('')}</div>`;
      };

      const toggleDiff = target => {
        const wrap = target.closest('.ph-file-wrap');
        const path = wrap.dataset.path;
        const panel = wrap.querySelector('.ph-diff');
        const open = !openDiffs.has(path);
        if (open) {
          openDiffs.add(path);
          panel.firstElementChild.innerHTML = diffHTML(path);
          if (!diffs.has(path) && !changes.files.find(file => file.path === path)?.isBinary) send({ type: 'readDiff', path });
        } else openDiffs.delete(path);
        panel.classList.toggle('open', open);
        target.setAttribute('aria-expanded', String(open));
      };

      // MARK: - Design

      designView.innerHTML = `
        <div class="ph-canvas" id="design-canvas" hidden><div class="ph-stage" id="design-stage"><iframe id="design-frame" title="Design preview" sandbox="allow-scripts" referrerpolicy="no-referrer"></iframe></div>
          <button class="ph-full-close" type="button" data-act="expand" aria-label="Leave full screen" hidden>${ic('x')}</button></div>
        <div class="ph-empty" id="design-empty" hidden></div>
        <div class="ph-shots" id="design-shots"></div>`;
      const designCanvas = find('design-canvas');
      const designStage = find('design-stage');
      let designFrame = find('design-frame');

      const selectedScreen = () => {
        const screens = design?.screens || [];
        return screens.find(candidate => candidate.id === selectedDesignScreen) || screens[0];
      };

      // A design is a live page, and it can need more memory than a phone browser gives one
      // tab. The browser then closes this page along with it. So the design is loaded only
      // while its tab is on screen, and put away as soon as the person looks elsewhere, so it
      // never runs unseen behind the chat or the list. The page keeps a note of the design it
      // is showing. A note still there when the page starts means that design closed the
      // page, so it is held back until the person asks for it.
      const designNoteKey = `code-station-pairing-${pairingID}-design`;
      let heldDesign;
      try { heldDesign = sessionStorage.getItem(designNoteKey) || undefined; } catch { /* private mode keeps no note */ }
      let shownDesign;
      const noteDesign = () => {
        try {
          if (shownDesign && !document.hidden) sessionStorage.setItem(designNoteKey, shownDesign);
          else sessionStorage.removeItem(designNoteKey);
        } catch { /* private mode keeps no note */ }
      };

      // Each design gets a new frame rather than a new address in the old one. Changing
      // a frame's address adds a step to the browser's history, so Back would step through
      // the designs instead of leaving the session. Taking the old frame out of the page is
      // also what makes sure the browser lets go of its memory.
      const swapDesignFrame = url => {
        if ((designFrame.getAttribute('src') || undefined) === url) return;
        const next = designFrame.cloneNode(false);
        next.removeAttribute('src');
        if (url) next.src = url;
        designFrame.replaceWith(next);
        designFrame = next;
      };

      const loadDesign = () => {
        const chosen = selectedScreen();
        const key = chosen && `${design.sessionID}/${chosen.id}/${design.revision}`;
        if (chosen && key !== heldDesign && tab === 'design' && screen === 'session') {
          designFrame.title = `Design preview: ${chosen.title}`;
          swapDesignFrame(`${chosen.url}?revision=${encodeURIComponent(design.revision)}`);
          shownDesign = key;
        } else {
          swapDesignFrame(undefined);
          shownDesign = undefined;
        }
        noteDesign();
      };

      const renderDesign = () => {
        const picked = selectedScreen();
        selectedDesignScreen = picked?.id;
        const held = !!picked && `${design.sessionID}/${picked.id}/${design.revision}` === heldDesign;
        const chosen = held ? undefined : picked;
        designCanvas.hidden = !chosen;
        const empty = find('design-empty');
        empty.hidden = !!chosen;
        loadDesign();
        if (held) {
          setDesignFull(false);
          empty.innerHTML = '<div><b>This design closed the page</b>It may need more memory than your phone can give it. You can still see it on your Mac.</div><button class="pb quiet" type="button" data-act="load-design">Try it again</button>';
        } else if (!chosen) {
          setDesignFull(false);
          const canStart = !!design?.canStartDesign && !design?.designState;
          empty.innerHTML = design?.designState === 'working'
            ? '<div><b>Making the design</b>It shows up here when the agent is done.</div>'
            : design?.designState === 'needsYou'
              ? '<div><b>The design is waiting for you</b>Answer the design agent in its conversation.</div><button class="pb quiet needs-mac" type="button" data-act="discuss">Open its conversation</button>'
              : canStart
                ? '<div><b>No design yet</b>Sketch the screens with the agent first, then build them.</div><button class="pb fill needs-mac" type="button" data-act="start-design">Start a design</button>'
                : design?.kind === 'design'
                  ? '<div><b>No design yet</b>Your design shows up here. Say what to design in the chat.</div>'
                  : '<div><b>No design yet</b>This session has no design.</div>';
        }
        const screens = design?.screens || [];
        const shots = find('design-shots');
        shots.hidden = !picked && !design?.designSessionID;
        shots.innerHTML = `${screens.length > 1 || picked ? screens.map(candidate => `<button class="ph-pill" type="button" data-screen="${esc(candidate.id)}" aria-pressed="${candidate.id === picked?.id}">${esc(candidate.title)}</button>`).join('') : ''}
          ${design?.hasConversation && conversation !== 'design' && chosen ? '<button class="ph-pill needs-mac" type="button" data-act="discuss">Discuss</button>' : ''}
          ${design?.designSessionID ? '<button class="ph-pill needs-mac" type="button" data-act="open-design">Open design</button>' : ''}
          ${chosen ? `<button class="ph-pill end" type="button" data-act="expand" aria-pressed="${designCanvas.classList.contains('full')}" aria-label="Show the design full screen">${ic('expand')}</button>` : ''}`;
        renderFoot();
        fitDesign();
      };

      const fixedScreen = () => {
        const chosen = selectedScreen();
        return chosen?.width > 0 && chosen?.height > 0 ? chosen : undefined;
      };

      // A fixed-size artboard is laid out at its own size and scaled down to the room
      // left, as on the Mac. A phone is far narrower than a desktop artboard, so showing it
      // unscaled would show only its top left corner.
      const fitDesign = () => {
        const fixed = fixedScreen();
        designCanvas.classList.toggle('fixed', !!fixed);
        if (!fixed) {
          designStage.style.width = designStage.style.height = '';
          designFrame.style.width = designFrame.style.height = designFrame.style.transform = '';
          return;
        }
        const style = getComputedStyle(designCanvas);
        const roomWidth = designCanvas.clientWidth - parseFloat(style.paddingLeft) - parseFloat(style.paddingRight) - 32;
        // In the pane a screen is shown about phone height, as the Mac's canvas shows it,
        // and full screen it takes all the room there is.
        const roomHeight = Math.min(designCanvas.classList.contains('full') ? Infinity : 430,
          designCanvas.clientHeight - parseFloat(style.paddingTop) - parseFloat(style.paddingBottom) - 32);
        if (roomWidth <= 0 || roomHeight <= 0) return;
        const scale = designActualSize ? 1 : Math.min(1, roomWidth / fixed.width, roomHeight / fixed.height);
        designStage.style.width = `${fixed.width * scale}px`;
        designStage.style.height = `${fixed.height * scale}px`;
        designFrame.style.width = `${fixed.width}px`;
        designFrame.style.height = `${fixed.height}px`;
        designFrame.style.transform = `scale(${scale})`;
      };

      const setDesignFull = on => {
        if (designCanvas.classList.contains('full') === on) return;
        designCanvas.classList.toggle('full', on);
        designCanvas.querySelector('.ph-full-close').hidden = !on;
        find('design-shots').querySelector('[data-act="expand"]')?.setAttribute('aria-pressed', String(on));
        requestAnimationFrame(fitDesign);
      };

      // MARK: - The request in an open session

      const renderAsk = (request, quiet) => {
        const previous = ask;
        ask = request || undefined;
        if (!ask) {
          askDown = false;
          denying = false;
          answerState.clear();
          denialDraft = '';
          if (sheet === 'ask' && !answeringAsk) closeSheet(true);
        } else if (previous?.id !== ask.id) {
          denying = false;
          questionAt = 0;
          answerState.clear();
          denialDraft = '';
          answeringAsk = null;
          // A request never takes the screen from someone typing or reading another sheet.
          const typing = document.activeElement === prompt;
          if ((sheet && sheet !== 'ask') || typing || screen !== 'session' && !quiet) askDown = true;
          else {
            askDown = false;
            openSheet('ask', quiet && !gate.hidden);
          }
        }
        renderStrip();
        renderAskbar();
      };

      const answerFor = question => {
        const saved = answerState.get(question.text) || { choices: new Set(), other: '' };
        const typed = saved.other.trim();
        if (typed) return typed;
        return question.options.filter(option => saved.choices.has(option.label)).map(option => option.label).join(', ');
      };

      const sheetAnswer = (target, payload, note) => {
        if (!ask || !send({ type: 'answerPermission', requestID: ask.id, ...payload })) return;
        answeringAsk = ask.id;
        target.classList.add('ok');
        target.innerHTML = ic('check');
        target.setAttribute('aria-label', 'Sent');
        sheetPanel.querySelectorAll('.pb').forEach(node => { if (node !== target) node.disabled = true; });
        if (note) toast(note);
        later(() => {
          if (sheet === 'ask') closeSheet(true);
          denying = false;
          questionAt = 0;
          answerState.clear();
          denialDraft = '';
          answeringAsk = null;
          if (!ask) renderAskbar();
        }, 420);
      };

      // MARK: - Sheets

      const openSheet = (kind, snap) => {
        if (!sheet) sheetReturn = document.activeElement;
        sheet = kind;
        renderSheet();
        sheetPanel.style.removeProperty('--drag');
        const show = () => { sheetPanel.classList.add('open'); scrim.classList.add('on'); };
        if (snap) snapNow(show);
        else show();
        home.inert = true;
        sessionPage.inert = true;
        gate.inert = true;
        if (!snap) sheetPanel.focus({ preventScroll: true });
      };

      const closeSheet = quiet => {
        if (!sheet) return;
        const kind = sheet;
        sheet = null;
        sheetPanel.classList.remove('open', 'dragging');
        scrim.classList.remove('on');
        sessionPage.inert = screen !== 'session';
        home.inert = screen === 'session';
        gate.inert = false;
        if (kind === 'ask' && ask && !quiet) askDown = true;
        renderAskbar();
        if (sheetReturn?.isConnected && !sheetReturn.disabled && !sheetReturn.closest('[inert], [hidden]')) sheetReturn.focus({ preventScroll: true });
        sheetReturn = undefined;
      };

      const renderSheet = swap => {
        let body = '';
        sheetPanel.classList.toggle('ask', sheet === 'ask');
        if (sheet === 'ask' && ask) {
          if (denying) {
            body = `<div class="ph-kind">Denying this ${toolWord(ask)}</div>
              <h2 class="ph-h">Tell the agent why</h2>
              <div class="ph-quick">${QUICK_REASONS.map(reason => `<button class="ph-pill" type="button" data-reason="${reason}">${reason}</button>`).join('')}</div>
              <textarea class="ph-area" id="deny-reason" maxlength="100000" placeholder="Add a reason, or leave it empty" aria-label="Why you are denying this">${esc(denialDraft)}</textarea>
              <div class="ph-actions"><button class="pb quiet" type="button" data-ask="back">Back</button><button class="pb danger needs-mac" type="button" data-ask="deny-send">Deny</button></div>`;
          } else if (ask.kind === 'question') {
            const questions = ask.questions || [];
            const at = Math.min(questionAt, questions.length - 1);
            const question = questions[at];
            if (!answerState.has(question.text)) answerState.set(question.text, { choices: new Set(), other: '' });
            const saved = answerState.get(question.text);
            const last = at === questions.length - 1;
            body = `<div class="ph-kind">${questions.length > 1 ? `Question ${at + 1} of ${questions.length}<span class="dots">${questions.map((_, index) => `<i class="${index === at ? 'on' : ''}"></i>`).join('')}</span>` : 'Question'}</div>
              <h2 class="ph-h q">${esc(question.text)}</h2>
              <div class="ph-opts" role="${question.multiSelect ? 'group' : 'radiogroup'}" aria-label="${esc(question.text)}">${question.options.map(option => {
                const chosen = saved.choices.has(option.label);
                return `<button class="ph-opt${question.multiSelect ? ' multi' : ''}${chosen ? ' chosen' : ''}" type="button" role="${question.multiSelect ? 'checkbox' : 'radio'}" aria-checked="${chosen}" data-option="${esc(option.label)}"><b>${esc(option.label)}</b>${option.description ? `<span>${esc(option.description)}</span>` : ''}</button>`;
              }).join('')}</div>
              <input class="ph-input" type="text" placeholder="Something else" aria-label="Something else" value="${esc(saved.other)}">
              <div class="ph-actions"><button class="pb quiet needs-mac" type="button" data-q="${at ? 'back' : 'skip'}">${at ? 'Back' : 'Skip'}</button>
                <button class="pb fill needs-mac" type="button" data-q="next"${answerFor(question) ? '' : ' disabled'}>${last ? (questions.length > 1 ? 'Send answers' : 'Send answer') : 'Next'}</button></div>`;
          } else {
            body = `<div class="ph-kind">Permission</div>
              <h2 class="ph-h">${ask.toolName === 'Bash' ? 'Allow this command?' : 'Allow this request?'}</h2>
              ${ask.toolName === 'Bash' ? '' : `<p class="ph-lead">${esc(ask.title || ask.toolName)}</p>`}
              <pre class="ph-subject">${esc(ask.subject || ask.title)}</pre>
              ${ask.runsIn ? `<div class="ph-where">${ic('branch')}<span>Runs in ${esc(ask.runsIn)}</span></div>` : ''}
              ${ask.detail ? `<p class="ph-detail">${esc(ask.detail)}</p>` : ''}
              <div class="ph-actions"><button class="pb deny needs-mac" type="button" data-ask="deny">Deny</button><button class="pb fill needs-mac" type="button" data-ask="allow">Allow once</button></div>
              ${ask.alwaysTitle ? `<button class="pb link needs-mac" type="button" data-ask="always">${esc(ask.alwaysTitle)}</button>` : ''}`;
          }
        } else if (sheet === 'new') {
          const projects = listing.projects.filter(project => !project.isMissing);
          const project = projects.find(candidate => candidate.id === newDraft.projectID) || projects[0];
          newDraft.projectID = project?.id;
          const designing = newDraft.mode === 'design';
          const grouped = project?.kind === 'workspace';
          body = `<h2 class="ph-h tight">Start a session</h2>
            <p class="ph-label">${projects.some(candidate => candidate.kind === 'workspace') ? 'Project or workspace' : 'Project'}</p>
            <div class="ph-chips">${projects.map(candidate => `<button class="ph-pick" type="button" data-project="${esc(candidate.id)}" aria-pressed="${candidate.id === project?.id}"${candidate.kind === 'workspace' ? ` aria-label="${esc(candidate.name)}, workspace"` : ''}>${tile(candidate, true)}${esc(candidate.name)}</button>`).join('')}</div>
            <p class="ph-label">First prompt</p>
            <textarea class="ph-area" id="new-prompt" maxlength="100000" placeholder="${designing ? 'What should it design?' : 'What should it do?'} You can leave this empty." aria-label="First prompt">${esc(newDraft.prompt)}</textarea>
            <p class="ph-label">Kind</p>
            <div class="ph-seg" style="--n:2;--at:${designing ? 1 : 0}" role="group" aria-label="Kind"><span class="ph-seg-thumb"></span>
              <button type="button" data-mode="chat" aria-pressed="${!designing}">Chat</button><button type="button" data-mode="design" aria-pressed="${designing}">${ic('spark')}Design</button></div>
            <p class="ph-hint">${designing ? 'Sketches the screens first. You build them after.' : 'Works on the code.'}</p>
            ${project?.isGit ? `<p class="ph-label">Where it works</p>
            <div class="ph-seg" style="--n:2;--at:${newDraft.worktree ? 0 : 1}" role="group" aria-label="Where it works"><span class="ph-seg-thumb"></span>
              <button type="button" data-tree="1" aria-pressed="${newDraft.worktree}">Its own worktree</button><button type="button" data-tree="0" aria-pressed="${!newDraft.worktree}">${grouped ? 'The project folders' : 'The project folder'}</button></div>
            <p class="ph-hint">${newDraft.worktree
              ? (grouped ? 'Each repository gets a separate checkout on a new branch, so it can run next to the others.' : 'A separate checkout on a new branch, so it can run next to the others.')
              : 'Edits the files on your Mac directly.'}</p>` : ''}
            <div class="ph-actions"><button class="pb quiet" type="button" data-new="cancel">Cancel</button><button class="pb fill needs-mac" type="button" data-new="start"${creating || !project ? ' disabled' : ''}>${creating ? '<span class="spin"></span>Starting' : designing ? 'Start design' : 'Start session'}</button></div>`;
        } else if (sheet === 'mac') {
          const lasts = lifetime();
          body = `<div class="ph-kind plain">Connection</div><h2 class="ph-h tight">${linkState === 'live' ? `Connected to ${esc(macName())}` : 'Not connected right now'}</h2>
            <ul class="ph-facts">
              <li><span class="g">${ic('wifi')}</span><div><b>${esc(hostAddress())}</b><small>Both devices need to stay on the same Wi-Fi.</small></div></li>
              <li><span class="g">${ic('eye')}</span><div><b>Every project and workspace on this Mac</b><small>You can read sessions, start them, send prompts and answer requests.</small></div></li>
              <li><span class="g">${ic('lock')}</span><div><b>Locking your phone is fine</b><small>${lasts ? `It reconnects on its own for ${lasts}.` : 'It reconnects on its own while the code lasts.'} After that, scan a new code.</small></div></li>
            </ul>
            <p class="ph-hint">To disconnect, press Stop sharing on your Mac.</p>
            <div class="ph-actions one"><button class="pb quiet" type="button" data-act="sheet-close">Close</button></div>`;
        } else if (sheet === 'unreachable') {
          const lasts = lifetime();
          body = `<div class="ph-kind">Not connected</div><h2 class="ph-h tight">Can't reach your Mac</h2>
            <ul class="ph-facts">
              <li><span class="g">${ic('moon')}</span><div><b>Is your Mac awake?</b><small>A sleeping Mac can't answer.</small></div></li>
              <li><span class="g">${ic('wifi')}</span><div><b>Are both on the same Wi-Fi?</b><small>Mobile data won't reach it.</small></div></li>
              <li><span class="g">${ic('clock')}</span><div><b>Has the code ended?</b><small>${lasts ? `It lasts ${lasts} after your phone leaves.` : 'It ends a while after your phone leaves.'} If so, scan a new one on your Mac.</small></div></li>
            </ul>
            <p class="ph-hint">Anything you were typing is still here. The page keeps trying on its own.</p>
            <div class="ph-actions one"><button class="pb fill" type="button" data-act="retry">Try again</button></div>`;
        } else if (sheet === 'implement') {
          body = `<h2 class="ph-h">Implement this design?</h2>
            <p class="ph-detail" style="margin:-4px 0 12px !important">The build starts from the design as it is now. Add anything the agent should know.</p>
            <textarea class="ph-area" id="build-notes" maxlength="100000" placeholder="Notes for the build. You can leave this empty." aria-label="Notes for the build"></textarea>
            <div class="ph-actions"><button class="pb quiet" type="button" data-act="sheet-close">Cancel</button><button class="pb fill needs-mac" type="button" data-act="implement-go">Implement</button></div>`;
        }
        sheetPanel.setAttribute('aria-label', { ask: 'Answer the agent', new: 'Start a session', mac: 'Connection', unreachable: "Can't reach your Mac", implement: 'Implement this design' }[sheet] || '');
        sheetPanel.innerHTML = `<button class="ph-grab" type="button" data-act="sheet-close" aria-label="Close"></button><div class="ph-sheet-body${swap ? ' swap' : ''}">${body}</div>`;
      };

      const onAsk = (target, what) => {
        if (what === 'deny') { denying = true; renderSheet(true); }
        else if (what === 'back') { denying = false; renderSheet(true); }
        else if (what === 'deny-send') {
          const reason = find('deny-reason').value.trim();
          sheetAnswer(target, reason ? { answer: 'deny', prompt: reason } : { answer: 'deny' });
        } else if (what === 'always') {
          sheetAnswer(target, { answer: 'allowAlways' }, ask.alwaysTitle ? `${ask.alwaysTitle.replace(/^Always allow/, 'Allowed')} from now on.` : undefined);
        } else sheetAnswer(target, { answer: 'allowOnce' });
      };

      const onQuestion = (target, what) => {
        const questions = ask.questions || [];
        if (what === 'skip') { sheetAnswer(target, { answer: 'deny' }); return; }
        if (what === 'back') { questionAt = Math.max(0, questionAt - 1); renderSheet(true); return; }
        if (questionAt < questions.length - 1) { questionAt += 1; renderSheet(true); return; }
        const answers = {};
        for (const question of questions) answers[question.text] = answerFor(question);
        sheetAnswer(target, { answer: 'answers', answers });
      };

      const pickOption = target => {
        const question = ask.questions[Math.min(questionAt, ask.questions.length - 1)];
        const saved = answerState.get(question.text);
        const label = target.dataset.option;
        saved.other = '';
        if (question.multiSelect) {
          if (saved.choices.has(label)) saved.choices.delete(label);
          else saved.choices.add(label);
        } else {
          saved.choices.clear();
          saved.choices.add(label);
        }
        sheetPanel.querySelectorAll('.ph-opt').forEach(node => {
          const on = saved.choices.has(node.dataset.option);
          node.classList.toggle('chosen', on);
          node.setAttribute('aria-checked', String(on));
        });
        sheetPanel.querySelector('.ph-input').value = '';
        sheetPanel.querySelector('[data-q="next"]').disabled = !answerFor(question);
      };

      const startSession = target => {
        const project = listing.projects.find(candidate => candidate.id === newDraft.projectID);
        if (!project || creating) return;
        newDraft.prompt = find('new-prompt').value;
        const place = project.kind === 'workspace' ? { workspaceID: project.id } : { projectID: project.id };
        if (!send({ type: 'createSession', ...place, mode: newDraft.mode,
                    worktree: !!project.isGit && newDraft.worktree, prompt: newDraft.prompt.trim() })) return;
        creating = true;
        target.innerHTML = '<span class="spin"></span>Starting';
        target.disabled = true;
      };

      // Works where the page has no clipboard access, which is every plain-HTTP page.
      const copyText = text => {
        const area = element('textarea');
        area.value = text;
        area.setAttribute('readonly', '');
        area.style.cssText = 'position:fixed;top:0;left:0;opacity:0';
        document.body.append(area);
        area.select();
        area.setSelectionRange(0, text.length);
        let copied = false;
        try { copied = document.execCommand('copy'); } catch { copied = false; }
        area.remove();
        if (!copied && navigator.clipboard) navigator.clipboard.writeText(text).catch(() => {});
        return copied || !!navigator.clipboard;
      };

      // MARK: - Connecting

      // Answers paired, ended or retry. A Mac that cannot be reached, or one busy with
      // other attempts, is tried again with the secret still in memory.
      const pair = async () => {
        try {
          const response = await fetch(`/m/${encodeURIComponent(pairingID)}/pair`, {
            method: 'POST', body: pairingSecret, cache: 'no-store', credentials: 'same-origin',
          });
          if (response.ok) return 'paired';
          return response.status === 403 ? 'ended' : 'retry';
        } catch { return 'retry'; }
      };

      let pairing = false;
      const connect = () => {
        clearTimeout(reconnectTimer);
        clearTimeout(authenticationTimer);
        if (pairingEnded || pairing) return;
        if (pairingSecret) {
          pairing = true;
          pair().then(answer => {
            pairing = false;
            if (answer === 'paired') {
              pairingSecret = null;
              connect();
            } else if (answer === 'ended') {
              pairingSecret = null;
              pairingEnded = true;
              setLink('ended');
            } else {
              failedAttempts += 1;
              setLink(everLive ? (failedAttempts >= unreachableAfter ? 'unreachable' : 'dropped') : 'connecting');
              reconnectTimer = setTimeout(connect, 1500);
            }
          });
          return;
        }
        const previous = socket;
        socket = undefined;
        previous?.close();
        authenticated = false;
        const scheme = location.protocol === 'https:' ? 'wss' : 'ws';
        const connection = new WebSocket(`${scheme}://${location.host}/socket/${pairingID}`);
        socket = connection;
        authenticationTimer = setTimeout(() => connection.close(), 10000);
        let reached = false;
        // The cookie rides on the handshake, so there is nothing to send until the Mac
        // answers with the list.
        connection.addEventListener('open', () => { reached = true; });
        connection.addEventListener('message', event => {
          if (socket !== connection) return;
          let payload;
          try { payload = JSON.parse(event.data); } catch { showError('The Mac sent an unreadable update.'); return; }
          receive(payload, connection);
        });
        connection.addEventListener('close', () => {
          if (socket !== connection) return;
          clearTimeout(authenticationTimer);
          authenticated = false;
          if (!reached) failedAttempts += 1;
          if (pairingEnded) return;
          setLink(everLive ? (failedAttempts >= unreachableAfter ? 'unreachable' : 'dropped') : 'connecting');
          reconnectTimer = setTimeout(connect, 1500);
        });
        connection.addEventListener('error', () => connection.close());
      };

      const receive = (payload, connection) => {
        if (payload.type === 'snapshot' || payload.type === 'directory') {
          clearTimeout(authenticationTimer);
          const first = !authenticated;
          if (first) {
            authenticated = true;
            failedAttempts = 0;
            everLive = true;
            setLink('live');
          }
          const arriving = !gate.hidden;
          if (payload.type === 'snapshot') {
            // The phone went back to the list while the link was down.
            if (wantList) {
              wantList = false;
              closing = true;
              send({ type: 'closeSession' });
              return;
            }
            if (closing && !opening) return;
            applySnapshot(payload);
          } else renderDirectory(payload);
          if (arriving) arrive(payload.type === 'directory');
        } else if (!authenticated) {
          if (payload.type === 'error' && payload.code === 'pairingEnded') endPairing(connection);
        } else if (payload.type === 'update') {
          if (screen === 'session' && !closing && !opening) applyUpdate(payload);
        } else if (payload.type === 'design') {
          if (payload.sessionID !== activeSessionID) return;
          design = payload;
          handingOver = false;
          renderDesign();
        } else if (payload.type === 'changes') {
          if (payload.sessionID === activeSessionID) applyChanges(payload);
        } else if (payload.type === 'diff') {
          if (payload.sessionID === activeSessionID) applyDiff(payload);
        } else if (payload.type === 'error') {
          if (payload.code === 'pairingEnded') { endPairing(connection); return; }
          showError(payload.message || 'Something went wrong on your Mac.');
          if (handingOver) { handingOver = false; renderContext(); }
          if (creating) { creating = false; if (sheet === 'new') renderSheet(); }
          if (opening) { opening = null; showList(); }
          if (answered.size) { answered.clear(); renderList(); }
          if (ask && sheet !== 'ask') { askDown = true; renderAskbar(); }
        }
      };

      const endPairing = connection => {
        pairingEnded = true;
        clearTimeout(reconnectTimer);
        clearTimeout(authenticationTimer);
        authenticated = false;
        setLink('ended');
        connection.close();
      };

      // MARK: - Taps and keys

      app.addEventListener('click', event => {
        const target = event.target.closest('button');
        if (!target || !app.contains(target) || pulled) return;
        const data = target.dataset;
        if (data.row || data.open) { openRow(data.row || data.open); return; }
        if (data.deck) { onDeck(target, data.deck); return; }
        if (data.ask) { onAsk(target, data.ask); return; }
        if (data.q) { onQuestion(target, data.q); return; }
        if (data.option !== undefined) { pickOption(target); return; }
        if (data.reason) {
          const field = target.closest('.ph-sheet-body, .ph-deck-body').querySelector('textarea');
          field.value = data.reason;
          if (field.id === 'deny-reason') denialDraft = data.reason;
          field.focus();
          return;
        }
        if (data.tab) { setTab(data.tab); return; }
        if (data.screen) {
          selectedDesignScreen = data.screen;
          renderDesign();
          if (!reducedMotion()) designStage.animate([{ transform: 'translateX(26px) scale(.97)', opacity: 0 }, { transform: 'none', opacity: 1 }], { duration: 340, easing: 'cubic-bezier(.2, .9, .25, 1.04)' });
          return;
        }
        if (data.project) {
          newDraft.prompt = find('new-prompt').value;
          newDraft.projectID = data.project;
          renderSheet();
          sheetPanel.querySelector(`[data-project="${CSS.escape(data.project)}"]`)?.scrollIntoView({ inline: 'center', block: 'nearest' });
          return;
        }
        if (data.mode) { newDraft.prompt = find('new-prompt').value; newDraft.mode = data.mode; renderSheet(); return; }
        if (data.tree) { newDraft.prompt = find('new-prompt').value; newDraft.worktree = data.tree === '1'; renderSheet(); return; }
        if (data.new === 'cancel') { closeSheet(); return; }
        if (data.new === 'start') { startSession(target); return; }
        if (data.tool && target.hasAttribute('aria-expanded')) {
          toggleTool(target);
          return;
        }
        if (target.classList.contains('ph-file')) { toggleDiff(target); return; }
        if (target === newButton) {
          if (!newDraft.projectID || !listing.projects.some(project => project.id === newDraft.projectID && !project.isMissing)) {
            newDraft = { projectID: listing.projects.find(project => !project.isMissing)?.id, mode: 'chat', worktree: true, prompt: '' };
          }
          openSheet('new');
          return;
        }
        if (target === clearSearch) { resetSearch(); return; }
        onAct(target, data.act);
      });

      const onAct = (target, act) => {
        if (act === 'mac') openSheet(linkState === 'unreachable' ? 'unreachable' : 'mac');
        else if (act === 'help') openSheet('unreachable');
        else if (act === 'sheet-close') closeSheet();
        else if (act === 'deck-close') { deckOpen = false; renderDeck(); }
        else if (act === 'deck-open') { deckOpen = true; renderDeck(); }
        else if (act === 'show-all') { showAll = true; renderList(); }
        else if (act === 'clear-search') resetSearch();
        else if (act === 'back') { if (history.state?.session) history.back(); else leaveSession(); }
        else if (act === 'stop') send({ type: 'stopTurn' });
        else if (act === 'queue') { queueOpen = !queueOpen; renderQueue(); }
        else if (act === 'ask-open') { askDown = false; renderAskbar(); openSheet('ask'); }
        else if (act === 'attach') fileInput.click();
        else if (act === 'refresh') {
          if (!send({ type: 'readChanges' })) return;
          if (!reducedMotion()) target.querySelector('.ic')?.animate([{ transform: 'rotate(0)' }, { transform: 'rotate(360deg)' }], { duration: 500, easing: 'ease-out' });
        } else if (act === 'expand') setDesignFull(!designCanvas.classList.contains('full'));
        else if (act === 'implement') {
          if (handingOver) return;
          if (design?.build === 'implement') { openSheet('implement'); return; }
          if (!send({ type: 'implementDesign' })) return;
          handingOver = true;
          renderContext();
        } else if (act === 'implement-go') {
          if (handingOver || !send({ type: 'implementDesign', prompt: find('build-notes').value.trim() })) return;
          handingOver = true;
          closeSheet(true);
          renderContext();
          toast('Build started. It shows up in your sessions.');
        } else if (act === 'load-design') { heldDesign = undefined; renderDesign(); }
        else if (act === 'start-design') send({ type: 'startDesign' });
        else if (act === 'discuss') send({ type: 'openConversation', conversation: 'design' });
        else if (act === 'main-chat') send({ type: 'openConversation', conversation: 'main' });
        else if (act === 'open-design') { if (design?.designSessionID) send({ type: 'openSession', sessionID: design.designSessionID, conversation: 'main' }); }
        else if (act === 'retry') { target.innerHTML = '<span class="spin"></span>Trying'; target.disabled = true; failedAttempts = 0; connect(); later(() => { if (sheet === 'unreachable') renderSheet(); }, 2500); }
        else if (act === 'copy-draft') { if (copyText(typedDraft())) target.innerHTML = `${ic('check')}Copied`; }
      };

      const onDeck = (target, what) => {
        const row = asks()[0];
        if (!row) return;
        if (what === 'allow') deckAnswer(target, 'allowOnce');
        else if (what === 'skip') deckAnswer(target, 'deny');
        else if (what === 'deny' || what === 'back') {
          deckDenying = what === 'deny' ? row.request.id : null;
          renderDeck();
          deck.querySelector('.ph-deck-body')?.classList.add('next');
        } else if (what === 'deny-send') deckAnswer(target, 'deny', deck.querySelector('textarea').value.trim());
      };

      const resetSearch = () => {
        query = '';
        search.value = '';
        renderList();
        scroller.scrollTop = 0;
      };

      search.addEventListener('input', () => { query = search.value; renderList(); scroller.scrollTop = query ? 150 : 0; });
      scroller.addEventListener('scroll', () => home.classList.toggle('scrolled', scroller.scrollTop > 96), { passive: true });
      scrim.addEventListener('click', () => closeSheet());

      app.addEventListener('input', event => {
        const field = event.target;
        if (field === prompt) onDraft();
        else if (field.id === 'deny-reason') denialDraft = field.value;
        else if (field.id === 'new-prompt') newDraft.prompt = field.value;
        else if (field.classList.contains('ph-input') && ask) {
          const question = ask.questions[Math.min(questionAt, ask.questions.length - 1)];
          const saved = answerState.get(question.text);
          saved.other = field.value;
          if (field.value.trim()) saved.choices.clear();
          sheetPanel.querySelectorAll('.ph-opt').forEach(node => { node.classList.toggle('chosen', saved.choices.has(node.dataset.option)); node.setAttribute('aria-checked', String(saved.choices.has(node.dataset.option))); });
          sheetPanel.querySelector('[data-q="next"]').disabled = !answerFor(question);
        }
      });

      compose.addEventListener('submit', event => {
        event.preventDefault();
        const text = prompt.value.trim();
        if (preparing) { showError('Still reading the attached files.'); return; }
        if (!text && !files.length) return;
        const attachments = files.map(({ name, data }) => ({ name, data }));
        if (!send({ type: 'sendPrompt', prompt: text, attachments })) return;
        sentPrompt = true;
        if (header.isBusy) toast('Saved. It sends when this turn ends.');
        prompt.value = '';
        files.forEach(file => file.preview && URL.revokeObjectURL(file.preview));
        files = [];
        drafts.delete(`${activeSessionID}:${conversation}`);
        renderFiles();
      });

      // On a phone the return key writes a new line. With a real keyboard it sends, and
      // Shift with return writes the new line.
      const typesWithKeys = matchMedia('(pointer: fine)');
      document.addEventListener('keydown', event => {
        if (event.key === 'Escape') {
          if (sheet) { event.preventDefault(); closeSheet(); }
          else if (designCanvas.classList.contains('full')) setDesignFull(false);
          return;
        }
        if (event.key === 'Enter' && !event.shiftKey && event.target === prompt && typesWithKeys.matches && !event.isComposing) {
          event.preventDefault();
          compose.requestSubmit();
          return;
        }
        if (event.key !== 'Tab' || !sheet) return;
        const focusable = [...sheetPanel.querySelectorAll('button:not(:disabled), input:not(:disabled), textarea:not(:disabled)')];
        const first = focusable[0], last = focusable.at(-1);
        if (!first) { event.preventDefault(); sheetPanel.focus(); }
        else if (event.shiftKey && (document.activeElement === first || document.activeElement === sheetPanel)) { event.preventDefault(); last.focus(); }
        else if (!event.shiftKey && (document.activeElement === last || document.activeElement === sheetPanel)) { event.preventDefault(); first.focus(); }
      });

      fileInput.addEventListener('change', () => {
        addFiles([...fileInput.files]);
        fileInput.value = '';
      });
      // A screenshot copied on the phone arrives as a file on the paste, with no text.
      prompt.addEventListener('paste', event => {
        const pasted = [...(event.clipboardData?.files || [])];
        if (!pasted.length) return;
        event.preventDefault();
        addFiles(pasted);
      });

      // Pulling a sheet or the request card down by its handle puts it away.
      let pull;
      let pulled = false;
      app.addEventListener('pointerdown', event => {
        const grab = event.target.closest('.ph-grab');
        if (!grab) return;
        const panel = grab.closest('.ph-sheet, .ph-deck');
        pull = { panel, startY: event.clientY, moved: 0, isSheet: panel.classList.contains('ph-sheet') };
        grab.setPointerCapture(event.pointerId);
        panel.classList.add('dragging');
      });
      app.addEventListener('pointermove', event => {
        if (!pull) return;
        pull.moved = Math.max(0, event.clientY - pull.startY);
        if (pull.isSheet) pull.panel.style.setProperty('--drag', `${pull.moved}px`);
        else pull.panel.style.transform = `translateY(${pull.moved}px)`;
      });
      const release = () => {
        if (!pull) return;
        const { panel, moved, isSheet } = pull;
        pull = null;
        panel.classList.remove('dragging');
        if (moved > 56) {
          pulled = true;
          setTimeout(() => { pulled = false; }, 0);
          if (isSheet) closeSheet();
          else { deckOpen = false; renderDeck(); }
        } else if (isSheet) panel.style.removeProperty('--drag');
        else panel.style.transform = '';
      };
      app.addEventListener('pointerup', release);
      app.addEventListener('pointercancel', release);

      window.addEventListener('popstate', () => { if (screen === 'session') leaveSession(); });
      // A phone that was locked comes back to a dead socket, so it tries at once rather
      // than waiting out the retry delay.
      document.addEventListener('visibilitychange', () => {
        if (document.visibilityState === 'visible' && !authenticated && !pairingEnded && socket?.readyState !== WebSocket.CONNECTING) connect();
        // A tab the phone drops while it sits in the background was not closed by the design.
        noteDesign();
      });
      window.addEventListener('pagehide', () => { shownDesign = undefined; noteDesign(); });
      new ResizeObserver(() => { find('list-pad').style.height = `${dock.offsetHeight - 8}px`; }).observe(dock);
      new ResizeObserver(fitDesign).observe(designCanvas);
      setInterval(() => {
        if (screen === 'session') renderStrip();
        else if (!deckHolding && !pull) renderList();
      }, 30000);

      renderGate();
      renderList();
      renderChanges();
      renderDesign();
      setTab('chat', true);
      setLink('connecting');
      connect();
    })();
