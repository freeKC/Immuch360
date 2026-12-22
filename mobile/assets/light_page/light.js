// The page of Send by light (Immuch360): it hands the file the app serves to VORQALUX's element, tells the app what
// the element says (small JSON posts to the session's events), and reads every 500 ms what the app asks of it (a stop,
// the countdown of the automatic stop). The sending starts only with a real click on the element's Start, under the
// element's own warning line: nothing here starts it. Esc while nothing is sent asks the app to close the window (the
// element stops itself on Esc while it sends). The element also takes a file the user chooses or drops on it ("Choose
// another file"): its name goes in the bar and its size to the app, whose automatic stop counts on it. On a phone the
// file is chosen in the app (its limit, its sheet and its estimate apply to it): the phone answers the element's file
// chooser with nothing and calls window.immuchChooserRefused(), and the bar says where to choose another file.

const sender = document.getElementById('sender');
const status = document.getElementById('status');
const keep = document.getElementById('keep');

const ACTIVE = new Set(['arming', 'sending', 'suspended']);
let texts = null;
let state = 'idle';
let stopsSeen = null;
let control = { stop: 0, remaining: null, keep: false };
let activeAtKey = false;
// The name of the file the element holds (the app's, or one the user chose or dropped)
let fileName = '';
// "Keep sending" clicked in this emission: kept until the emission ends, whatever a poll already in flight says
let keepAsked = false;
// "Choose another file" answered with nothing by the phone: the bar says to choose it in the app, until a file is taken
// or a sending starts
let chooserRefused = false;

function post(type, fields = {}) {
  const body = JSON.stringify({ type, ...fields });
  return fetch('events', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body, cache: 'no-store' })
    .then(() => true, () => false);
}

// PROBE (temporary, follow-up of 21 December 2026): the order of the events that lead to a plan of 1 x 1 px. Each
// line goes to the app as a "plan" event with ok false and a "probe" field (the integration test prints it)
let probeN = 0;
let probeFrames = 0;
const probeBox = (element) => {
  if (!element) return null;
  const r = element.getBoundingClientRect();
  return [Math.round(r.width * 100) / 100, Math.round(r.height * 100) / 100];
};
function probe(what, extra = {}) {
  let canvas = null;
  try {
    canvas = sender.shadowRoot && sender.shadowRoot.querySelector('canvas');
  } catch (error) {
    canvas = null;
  }
  const vv = window.visualViewport;
  post('plan', {
    ok: false,
    probe: what,
    n: ++probeN,
    t: Math.round(performance.now()),
    win: [window.innerWidth, window.innerHeight],
    doc: [document.documentElement.clientWidth, document.documentElement.clientHeight],
    vv: vv ? [vv.width, vv.height, vv.scale] : null,
    dpr: window.devicePixelRatio,
    vis: document.visibilityState,
    ready: document.readyState,
    host: probeBox(sender),
    canvas: probeBox(canvas),
    buffer: canvas ? [canvas.width, canvas.height] : null,
    phys: Array.isArray(sender._phys) ? [...sender._phys] : null,
    exact: sender._exactBox,
    state: sender._state,
    raf: probeFrames,
    ...extra,
  });
}
probe('script');
(() => {
  const frame = () => {
    probeFrames += 1;
    if (probeFrames === 1) probe('first-frame');
    if (performance.now() < 120000) requestAnimationFrame(frame);
  };
  requestAnimationFrame(frame);
  let canvas = null;
  try {
    canvas = sender.shadowRoot && sender.shadowRoot.querySelector('canvas');
  } catch (error) {
    canvas = null;
  }
  const size = (entry) => [Math.round(entry.contentRect.width * 100) / 100, Math.round(entry.contentRect.height * 100) / 100];
  new ResizeObserver((entries) => probe('ro-host', { size: size(entries[entries.length - 1]) })).observe(sender);
  if (canvas) {
    new ResizeObserver((entries) => {
      const e = entries[entries.length - 1];
      const d = e.devicePixelContentBoxSize && e.devicePixelContentBoxSize[0];
      probe('ro-canvas', { size: size(e), device: d ? [d.inlineSize, d.blockSize] : null });
    }).observe(canvas);
  }
  if (typeof sender._onResize === 'function') {
    const onResize = sender._onResize;
    sender._onResize = function (entries) {
      const e = entries[entries.length - 1];
      const d = e.devicePixelContentBoxSize && e.devicePixelContentBoxSize[0];
      probe('el-resize-in', { size: size(e), device: d ? [d.inlineSize, d.blockSize] : null });
      const result = onResize.call(this, entries);
      probe('el-resize-out', { planTimer: !!this._planTimer });
      return result;
    };
  }
  if (typeof sender._requestPlan === 'function') {
    const requestPlan = sender._requestPlan;
    sender._requestPlan = function () {
      probe('el-plan', { engine: !!this._engine, zone: typeof this._zone === 'function' ? this._zone() : null });
      return requestPlan.call(this);
    };
  }
  document.addEventListener('visibilitychange', () => probe('visibility'));
  window.addEventListener('resize', () => probe('window-resize'));
  window.addEventListener('pageshow', () => probe('pageshow'));
  window.addEventListener('load', () => probe('load'));
  sender.addEventListener('vorqalux-plan', (event) => probe('plan-event', { detailOk: (event.detail || {}).ok }));
  sender.addEventListener('vorqalux-state', (event) => probe('state-event', { to: (event.detail || {}).state }));
  for (const at of [250, 500, 1000, 2000, 3000, 5000, 8000, 12000, 20000, 30000, 45000, 60000, 90000]) {
    setTimeout(() => probe('tick'), at);
  }
})();

function clock(seconds) {
  const s = Math.max(0, Math.round(seconds));
  return `${Math.floor(s / 60)}:${String(s % 60).padStart(2, '0')}`;
}

// A text of the bar with its placeholder filled (a function, so that a name holding "$&" stays as it is)
function fill(text, key, value) {
  return text.replace(key, () => value);
}

function showBar() {
  if (!texts) return;
  let line = fill(texts.ready, '{name}', fileName);
  let offerKeep = false;
  if (chooserRefused && !ACTIVE.has(state) && texts.chooserRefused) {
    line = texts.chooserRefused;
  }
  if (ACTIVE.has(state)) {
    if (control.keep || keepAsked) {
      line = texts.untilStop;
    } else if (typeof control.remaining === 'number') {
      line = fill(texts.stopsIn, '{time}', clock(control.remaining));
      offerKeep = true;
    } else {
      line = fill(texts.sending, '{name}', fileName);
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
      if (!ACTIVE.has(state)) keepAsked = false;
      if (ACTIVE.has(state)) chooserRefused = false;
      showBar();
    }
    post(name, detail);
  });
}

// The element took a file, the app's or one the user chose or dropped: the bar says its name, the app gets its size
sender.addEventListener('vorqalux-ready', (event) => {
  const detail = event.detail || {};
  if (typeof detail.name === 'string') fileName = detail.name;
  chooserRefused = false;
  showBar();
  post('ready', { name: detail.name, size: detail.size });
});

// Called by the phone that answered the element's file chooser with nothing (Android's onShowFileChooser, the iPhone's
// page script): the bar says to close this and choose the other file in Immuch360
window.immuchChooserRefused = () => {
  chooserRefused = true;
  showBar();
};

keep.addEventListener('click', () => {
  keepAsked = true;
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
  fileName = texts.name;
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
