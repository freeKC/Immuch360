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

// The element plans its frame when it takes the file, on the area its own ResizeObserver measured, and a resize
// observer answers only at a rendering update of the web view. On a slow web view the file was read and prepared
// before the first one (the iOS 16.4 simulator, 21 December 2026: the page's script ran, the element took the file and
// planned on "surface 1 × 1 px", the first rendering update came later, and the element only planned again at that
// resize; the page could send only once one came). So the element gets the file once this page's own observer saw its
// box: that answer comes in the same rendering update as the element's own, after it (observers answer in the order
// they were made, and the element made its own when it was defined, before this script ran). Without a box after
// SIZE_WAIT_MS, an error line says so and the element gets the file anyway: it plans again at its first resize.
const SIZE_WAIT_MS = 10000;
// A box smaller than this holds no frame (the element needs some 518 x 291 physical pixels): not a size yet
const MIN_BOX_PX = 16;
// Whether a rendering update gave the element its box (told with a plan that fails, for the next failure)
let sized = false;
const elementSized = new Promise((resolve) => {
  let timer = null;
  const observer = new ResizeObserver((entries) => {
    const rect = entries[entries.length - 1].contentRect;
    if (rect.width < MIN_BOX_PX || rect.height < MIN_BOX_PX) return;
    sized = true;
    observer.disconnect();
    clearTimeout(timer);
    resolve(true);
  });
  observer.observe(sender);
  timer = setTimeout(() => {
    observer.disconnect();
    resolve(sized);
  }, SIZE_WAIT_MS);
});

/** The element's box in CSS pixels, rounded */
function box() {
  const rect = sender.getBoundingClientRect();
  return [Math.round(rect.width), Math.round(rect.height)];
}

function post(type, fields = {}) {
  const body = JSON.stringify({ type, ...fields });
  return fetch('events', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body, cache: 'no-store' })
    .then(() => true, () => false);
}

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
    // A plan that fails says whether the element had a size, and its box: what would explain the next failure
    post(name, name === 'plan' && !detail.ok ? { ...detail, sized, box: box() } : detail);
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
  if (!(await elementSized)) {
    const [width, height] = box();
    const seconds = SIZE_WAIT_MS / 1000;
    post('error', {
      where: 'size',
      message: `no size from the web view in ${seconds} s (element ${width} x ${height} CSS px, `
        + `${document.visibilityState})`,
    });
  }
  try {
    await sender.prepare(file, texts.name);
    post('prepared');
  } catch (error) {
    post('error', { where: 'prepare', message: `${error && error.message}` });
  }
}

start();
