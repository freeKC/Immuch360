// The page of Send by light (Immuch360): it hands the file the app serves to VORQALUX's element, tells the app what
// the element says (small JSON posts to the session's events), and reads every 500 ms what the app asks of it (a stop,
// the countdown of the automatic stop). The sending starts only with a real click on the element's Start, under the
// element's own warning line: nothing here starts it. Esc while nothing is sent asks the app to close the window (the
// element stops itself on Esc while it sends).

const sender = document.getElementById('sender');
const status = document.getElementById('status');
const keep = document.getElementById('keep');

const ACTIVE = new Set(['arming', 'sending', 'suspended']);
let texts = null;
let state = 'idle';
let stopsSeen = null;
let control = { stop: 0, remaining: null, keep: false };
let activeAtKey = false;

function post(type, fields = {}) {
  const body = JSON.stringify({ type, ...fields });
  return fetch('events', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body, cache: 'no-store' })
    .then(() => true, () => false);
}

function clock(seconds) {
  const s = Math.max(0, Math.round(seconds));
  return `${Math.floor(s / 60)}:${String(s % 60).padStart(2, '0')}`;
}

function showBar() {
  if (!texts) return;
  let line = texts.ready;
  let offerKeep = false;
  if (ACTIVE.has(state)) {
    if (control.keep) {
      line = texts.untilStop;
    } else if (typeof control.remaining === 'number') {
      line = texts.stopsIn.replace('{time}', clock(control.remaining));
      offerKeep = true;
    } else {
      line = texts.sending;
    }
  }
  if (status.textContent !== line) status.textContent = line;
  keep.hidden = !offerKeep;
}

for (const name of ['plan', 'start', 'stop', 'state', 'error']) {
  sender.addEventListener(`vorqalux-${name}`, (event) => {
    const detail = event.detail || {};
    if (name === 'state') {
      state = detail.state || state;
      showBar();
    }
    post(name, detail);
  });
}

keep.addEventListener('click', () => {
  control.keep = true;
  showBar();
  post('keep');
});

// The state before the element's own listener sees the key (window capture runs first)
window.addEventListener('keydown', (event) => { activeAtKey = ACTIVE.has(state); }, true);
window.addEventListener('keydown', (event) => {
  if (event.key === 'Escape' && !activeAtKey) {
    post('close');
  }
});

async function poll() {
  try {
    const response = await fetch('control', { cache: 'no-store' });
    if (response.ok) {
      control = await response.json();
      if (stopsSeen === null) {
        stopsSeen = control.stop;
      } else if (control.stop > stopsSeen) {
        stopsSeen = control.stop;
        if (ACTIVE.has(state)) sender.stop();
      }
      showBar();
    }
  } catch (error) {
    // The app is closing the page: nothing to do
  }
  setTimeout(poll, 500);
}

async function start() {
  try {
    texts = await (await fetch('light.json', { cache: 'no-store' })).json();
  } catch (error) {
    post('error', { where: 'page', message: 'light.json' });
    return;
  }
  document.documentElement.lang = texts.lang;
  document.title = texts.title;
  sender.setAttribute('lang', texts.lang);
  keep.textContent = texts.keep;
  showBar();
  poll();
  await customElements.whenDefined('vorqalux-sender');
  let file;
  try {
    const response = await fetch('file', { cache: 'no-store' });
    if (!response.ok) throw new Error(`${response.status}`);
    file = await response.blob();
  } catch (error) {
    post('error', { where: 'file', message: `${error && error.message}` });
    return;
  }
  try {
    await sender.prepare(file, texts.name);
    post('prepared');
  } catch (error) {
    post('error', { where: 'prepare', message: `${error && error.message}` });
  }
}

start();
