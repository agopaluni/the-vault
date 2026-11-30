// The Vault — website behaviour: the before/after card viewer, circling
// takes, and the four-step tabs. No dependencies, no tracking.
(() => {
  const card = window.CARD || [];
  const reduceMotion = matchMedia('(prefers-reduced-motion: reduce)').matches;

  // Scene colours: the app's 12-hue data palette, assigned per scene by a
  // stable hash so "2D" is always the same colour (DESIGN.md: data, not chrome).
  const PALETTE = ['#FF8A5B', '#5BC0EB', '#9BC53D', '#E55934', '#A78BFA', '#FDE74C',
                   '#F472B6', '#34D399', '#60A5FA', '#FBBF24', '#F87171', '#2DD4BF'];
  const colourFor = (scene) => {
    let h = 0;
    for (const ch of scene) h = (h * 31 + ch.charCodeAt(0)) >>> 0;
    return PALETTE[h % PALETTE.length];
  };
  // Where each script scene takes place (names only; no addresses are published).
  const PLACE = { '1': "Jai and Kat's apartment", '2': 'Washington Square Park bench',
                  '3': "Jai and Kat's apartment", '4': "Jai and Kat's apartment, on set" };
  const ICON = { slate: 'i-slate', callout: 'i-callout', claude: 'i-claude', you: 'i-you' };
  const HOW = { slate: 'slate', callout: 'callout', claude: 'Claude', you: 'you' };
  const mmss = (s) => `${Math.floor(s / 60)}:${String(s % 60).padStart(2, '0')}`;
  const el = (tag, attrs = {}, html = '') => {
    const n = document.createElement(tag);
    for (const [k, v] of Object.entries(attrs)) n.setAttribute(k, v);
    n.innerHTML = html;
    return n;
  };
  const icon = (id) => `<svg class="ic" aria-hidden="true"><use href="#${id}"/></svg>`;

  // ---- Before: the card as the camera wrote it -------------------------
  const files = document.getElementById('files');
  if (files) {
    for (const c of card) {
      const size = c.mb >= 1000 ? (c.mb / 1000).toFixed(1) + ' GB' : Math.round(c.mb) + ' MB';
      files.append(el('li', {}, `${c.f}.MP4<span><span class="mb">${size} · </span>${mmss(c.s)}</span>`));
    }
  }

  // ---- After: grouped by scene, as The Vault logs it --------------------
  const log = document.getElementById('log');
  if (log) {
    // Script order: 1A, 1B, 1B2 … 4I, then inserts, room tone, unslated.
    const rank = (sc) => {
      const m = /^(\d+)([A-Z]*)(\d*)$/.exec(sc);
      if (!m) return [1, { INS: 0, RT: 1 }[sc] ?? 2, '', 0];
      return [0, Number(m[1]), m[2], Number(m[3] || 0)];
    };
    const cmp = (a, b) => {
      const x = rank(a.sc), y = rank(b.sc);
      for (let i = 0; i < 4; i++) if (x[i] !== y[i]) return x[i] < y[i] ? -1 : 1;
      return (a.n || a.f).localeCompare(b.n || b.f, undefined, { numeric: true });
    };
    const groups = new Map();
    for (const c of [...card].sort(cmp)) {
      if (!groups.has(c.sc)) groups.set(c.sc, []);
      groups.get(c.sc).push(c);
    }
    for (const [scene, clips] of groups) {
      const sec = el('div', { class: 'scene' });
      let title, sub = '', colour = '#6E6E78';
      if (scene === 'INS') { title = 'Inserts'; }
      else if (scene === 'RT') { title = 'Room tone'; }
      else if (scene === '?') { title = 'No slate'; sub = 'tail ends, false starts'; }
      else { title = `Scene ${scene}`; sub = PLACE[scene.match(/^\d+/)?.[0]] || ''; colour = colourFor(scene); }
      sec.append(el('h4', { style: `--c:${colour}` }, `<i></i>${title}${sub ? ` <small>${sub}</small>` : ''}`));
      for (const c of clips) {
        const how = c.ev.length ? `read from ${c.ev.map((e) => HOW[e]).join(', ')}` : 'not slated';
        const b = el('button', {
          class: 'take' + (c.n ? '' : ' none'), type: 'button', 'aria-pressed': 'false',
          'aria-label': `${c.n || c.f}, ${c.f}.MP4, ${mmss(c.s)}, ${how}. Circle this take.`,
          title: c.n ? `${c.f}.MP4 · ${how}` : `${c.f}.MP4`,
        }, `<b>${c.n || c.f}</b><svg class="ic star" aria-hidden="true"><use href="#i-star"/></svg>` +
           `<span class="from">${c.ev.map((e) => icon(ICON[e])).join('')}</span>`);
        sec.append(b);
      }
      log.append(sec);
    }
    // Circle a take (the app's ⌘K): a visitor marks their own keepers.
    log.addEventListener('click', (e) => {
      const t = e.target.closest('.take');
      if (t && !t.classList.contains('none')) t.setAttribute('aria-pressed', t.getAttribute('aria-pressed') === 'true' ? 'false' : 'true');
    });
  }

  // ---- The divider -------------------------------------------------------
  const compare = document.getElementById('compare');
  const divider = compare?.querySelector('.divider');
  if (compare && divider) {
    let pos = 50;
    const set = (p) => {
      pos = Math.max(0, Math.min(100, p));
      compare.style.setProperty('--pos', pos + '%');
      divider.setAttribute('aria-valuenow', Math.round(pos));
      divider.setAttribute('aria-valuetext', pos < 10 ? 'Showing the card as shot' : pos > 90 ? 'Showing the logged card' : `${Math.round(100 - pos)}% logged`);
    };
    const fromEvent = (e) => {
      const r = compare.getBoundingClientRect();
      return ((e.clientX - r.left) / r.width) * 100;
    };
    let dragging = false;
    divider.addEventListener('pointerdown', (e) => {
      dragging = true; divider.classList.add('dragging'); divider.setPointerCapture(e.pointerId); cancelSweep();
    });
    divider.addEventListener('pointermove', (e) => { if (dragging) set(fromEvent(e)); });
    const end = () => { dragging = false; divider.classList.remove('dragging'); };
    divider.addEventListener('pointerup', end);
    divider.addEventListener('pointercancel', end);
    // Clicking anywhere on the before side (not a take) moves the line there.
    compare.addEventListener('click', (e) => {
      if (e.target.closest('.take') || e.target.closest('.divider')) return;
      cancelSweep(); set(fromEvent(e));
    });
    divider.addEventListener('keydown', (e) => {
      const step = e.shiftKey ? 25 : 5;
      const map = { ArrowLeft: pos - step, ArrowRight: pos + step, Home: 0, End: 100, PageDown: pos - 25, PageUp: pos + 25 };
      if (e.key in map) { e.preventDefault(); cancelSweep(); set(map[e.key]); }
    });

    // The one authored moment: when the viewer first comes into view the
    // line sweeps across once, so the "after" reads before anyone has to
    // discover the handle. Skipped under Reduce Motion.
    let raf = 0, swept = false;
    const cancelSweep = () => { cancelAnimationFrame(raf); swept = true; };
    const sweep = () => {
      if (swept || reduceMotion) return;
      swept = true;
      const keys = [[0, 50], [650, 14], [1500, 86], [2300, 58]];
      const t0 = performance.now();
      const ease = (t) => 1 - Math.pow(1 - t, 4);
      const tick = (now) => {
        const t = now - t0;
        const i = keys.findIndex(([at]) => at > t);
        if (i === -1) { set(keys[keys.length - 1][1]); return; }
        const [a0, p0] = keys[i - 1], [a1, p1] = keys[i];
        set(p0 + (p1 - p0) * ease((t - a0) / (a1 - a0)));
        raf = requestAnimationFrame(tick);
      };
      raf = requestAnimationFrame(tick);
    };
    if ('IntersectionObserver' in window) {
      const io = new IntersectionObserver((entries) => {
        if (entries.some((en) => en.isIntersecting)) { setTimeout(sweep, 500); io.disconnect(); }
      }, { threshold: 0.6 });
      io.observe(compare);
    }
  }

  // ---- Step tabs (WAI-ARIA tabs pattern) ---------------------------------
  const tabs = [...document.querySelectorAll('[role="tab"]')];
  const select = (tab, focus) => {
    for (const t of tabs) {
      const on = t === tab;
      t.setAttribute('aria-selected', on);
      t.tabIndex = on ? 0 : -1;
      const panel = document.getElementById(t.getAttribute('aria-controls'));
      panel.hidden = !on;
      if (on && !reduceMotion) { panel.classList.remove('entering'); void panel.offsetWidth; panel.classList.add('entering'); }
    }
    if (focus) tab.focus();
  };
  tabs.forEach((t, i) => {
    t.addEventListener('click', () => select(t));
    t.addEventListener('keydown', (e) => {
      const next = { ArrowRight: tabs[(i + 1) % tabs.length], ArrowLeft: tabs[(i - 1 + tabs.length) % tabs.length], Home: tabs[0], End: tabs[tabs.length - 1] }[e.key];
      if (next) { e.preventDefault(); select(next, true); }
    });
  });
  // The app's own shortcuts: ⌘1–⌘4 switch steps (Ctrl on other systems).
  document.addEventListener('keydown', (e) => {
    if ((e.metaKey || e.ctrlKey) && !e.altKey && /^[1-4]$/.test(e.key) && tabs.length) {
      e.preventDefault();
      select(tabs[Number(e.key) - 1], true);
      document.getElementById('how').scrollIntoView({ behavior: reduceMotion ? 'auto' : 'smooth' });
    }
  });

  // ---- Bug report: pre-fill the email -------------------------------------
  const report = document.getElementById('report');
  if (report) {
    const body = 'What happened?\n\n\nWhat did you expect instead?\n\n\nSteps to get there:\n1.\n2.\n\n' +
      'Your Mac and macOS version:\nThe Vault version (The Vault ▸ About The Vault):\n\n(Screenshots help: attach them.)';
    report.href = 'mailto:atharv@dusklightmedia.com?subject=' + encodeURIComponent('The Vault — bug report') +
      '&body=' + encodeURIComponent(body);
  }
})();
