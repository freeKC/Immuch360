// The light page of Send by light (assets/light_page/light.js) run in Node, in a fake of what it reads of its web view:
// its three elements (the bar's status and keep button, VORQALUX's element), the app's answers (light.json, control,
// file, events), the resize observers and the clock. The page's script is evaluated as the web view evaluates it (a
// strict script with nothing imported), with these fakes as its globals. VORQALUX's element is a fake too: it records
// the file it is given and the attributes set on it, and the test plays its events (state, plan, ready). For a TV
// (lot VQ-TV-SEND) the element has a shadow root of fake controls (its buttons and speed choices) that the test shows,
// hides, enables and disables as the element would, the document tracks the focus, and the test presses the keys of a
// remote on the window.
import { readFileSync } from 'node:fs';

const source = readFileSync(new URL('../../assets/light_page/light.js', import.meta.url), 'utf8');

class Target {
  constructor() {
    this.listeners = new Map();
  }

  addEventListener(type, listener) {
    if (!this.listeners.has(type)) this.listeners.set(type, []);
    this.listeners.get(type).push(listener);
  }

  removeEventListener(type, listener) {
    const list = this.listeners.get(type) || [];
    const at = list.indexOf(listener);
    if (at >= 0) list.splice(at, 1);
  }

  fire(type, fields = {}) {
    for (const listener of [...(this.listeners.get(type) || [])]) listener({ type, ...fields });
  }
}

/** The document's focus, shared by the page's elements and the element's shadow root */
const focus = { document: null, active: null };

class Element extends Target {
  constructor() {
    super();
    this.textContent = '';
    this.hidden = false;
    this.attributes = {};
    this.box = [0, 0];
    this.tagName = 'DIV';
    this.disabled = false;
    // Laid out: a control in a hidden panel has no client rects
    this.rendered = true;
    this.clicks = 0;
  }

  getClientRects() {
    return this.rendered && !this.hidden ? [{ width: 1, height: 1 }] : [];
  }

  focus() {
    focus.active = this;
  }

  click() {
    this.clicks += 1;
    if (this.type === 'radio') this.checked = true;
    this.fire('click');
  }

  setAttribute(name, value) {
    this.attributes[name] = String(value);
  }

  getAttribute(name) {
    return name in this.attributes ? this.attributes[name] : null;
  }

  getBoundingClientRect() {
    return { x: 0, y: 0, top: 0, left: 0, width: this.box[0], height: this.box[1] };
  }
}

/** A control of the element's shadow root: a button (its Stop, Start, Start again...) or a speed choice */
export class Control extends Element {
  constructor({ tag = 'BUTTON', type = 'button', act = null, className = '', hidden = false, disabled = false } = {}) {
    super();
    this.tagName = tag;
    this.type = type;
    this.dataset = act ? { act } : {};
    this.className = className;
    this.classList = { contains: (name) => this.className.split(' ').includes(name) };
    this.hidden = hidden;
    this.disabled = disabled;
    this.checked = false;
  }
}

/** The element's shadow root: its controls in their order, the focus inside it, its adopted style sheets */
class ShadowRoot {
  constructor(host) {
    this.host = host;
    this.controls = [];
    this.adoptedStyleSheets = [{ element: true }];
  }

  querySelectorAll(selector) {
    if (selector !== 'button, input') throw new Error(`the fake shadow root knows no selector ${selector}`);
    return this.controls.filter((control) => control.tagName === 'BUTTON' || control.tagName === 'INPUT');
  }

  get activeElement() {
    return this.controls.includes(focus.active) ? focus.active : null;
  }

  contains(node) {
    return this.controls.includes(node);
  }
}

/** VORQALUX's element as the page sees it: prepare, stop, its events and its attributes */
class Sender extends Element {
  constructor() {
    super();
    this.given = [];
    this.stops = 0;
    this.shadowRoot = new ShadowRoot(this);
  }

  /** The controls of the element's shadow root, by a short name, as the element shows them */
  show(controls) {
    this.shadowRoot.controls = controls;
    if (focus.active && !controls.includes(focus.active) && focus.active !== focus.document?.keep) focus.active = null;
  }

  async prepare(file, name) {
    this.given.push({ file, name });
  }

  stop() {
    this.stops += 1;
  }

  /** One of the element's events (vorqalux-state, vorqalux-plan, vorqalux-ready...), as it dispatches them */
  emit(name, detail) {
    this.fire(`vorqalux-${name}`, { detail });
  }
}

/** A clock whose timers run only when the test moves it on */
class Clock {
  constructor() {
    this.now = 0;
    this.timers = [];
    this.next = 1;
  }

  setTimeout(callback, ms = 0) {
    const id = this.next++;
    this.timers.push({ id, at: this.now + Math.max(0, ms), callback });
    return id;
  }

  clearTimeout(id) {
    this.timers = this.timers.filter((timer) => timer.id !== id);
  }

  /** The timers due within [ms], in their order */
  run(ms) {
    const end = this.now + ms;
    for (;;) {
      const due = this.timers.filter((timer) => timer.at <= end).sort((a, b) => a.at - b.at || a.id - b.id)[0];
      if (!due) break;
      this.timers = this.timers.filter((timer) => timer !== due);
      this.now = due.at;
      due.callback();
    }
    this.now = end;
  }
}

/**
 * Loads the page in a fake web view whose app serves light.json (with [texts]) and a file of [fileBytes] bytes.
 * Returns its elements, what it posted, and helpers to play the web view (a rendering update) and the clock.
 */
export async function loadPage({ texts = {}, fileBytes = 20480, screen = { width: 960, height: 540, dpr: 2 } } = {}) {
  focus.active = null;
  const sender = new Sender();
  const status = new Element();
  const keep = new Element();
  keep.tagName = 'BUTTON';
  keep.type = 'button';
  const byId = { sender, status, keep };
  const events = [];
  const clock = new Clock();
  const control = { stop: 0, remaining: null, keep: false };
  const window = new Target();
  Object.assign(window, { innerWidth: screen.width, innerHeight: screen.height, devicePixelRatio: screen.dpr });
  const document = new Target();
  const documentElement = new Element();
  documentElement.lang = 'en';
  Object.assign(document, {
    getElementById: (id) => byId[id] || null,
    documentElement,
    title: '',
    visibilityState: 'visible',
    keep,
  });
  // Laid out, never disabled nor hidden: the focus rests on it when no control has it, as in a web view
  const body = new Element();
  body.tagName = 'BODY';
  document.body = body;
  Object.defineProperty(document, 'activeElement', {
    get: () => (focus.active && sender.shadowRoot.controls.includes(focus.active) ? sender : focus.active || body),
  });
  focus.document = document;
  class CSSStyleSheet {
    replaceSync(text) {
      this.text = text;
    }
  }
  const observers = new Set();
  class ResizeObserver {
    constructor(callback) {
      this.callback = callback;
      this.targets = new Set();
      observers.add(this);
    }

    observe(target) {
      this.targets.add(target);
    }

    unobserve(target) {
      this.targets.delete(target);
    }

    disconnect() {
      this.targets.clear();
      observers.delete(this);
    }
  }
  const answer = (value) => ({ ok: true, status: 200, json: async () => value, blob: async () => value });
  const fetch = async (url, options = {}) => {
    if (url === 'light.json') {
      return answer({
        v: 1,
        lang: 'en',
        name: 'photo.jpg',
        size: fileBytes,
        title: 'Send by light',
        ready: 'Swipe down to close. {name}',
        sending: 'Sending {name}',
        stopsIn: 'Stops by itself in {time}',
        untilStop: 'Sending until you stop',
        keep: 'Keep sending',
        ...texts,
      });
    }
    if (url === 'control') return answer({ ...control });
    if (url === 'file') return answer({ size: fileBytes, type: 'application/octet-stream' });
    if (url === 'events') {
      events.push(JSON.parse(options.body));
      return answer({});
    }
    return { ok: false, status: 404, json: async () => ({}), blob: async () => null };
  };
  const customElements = { whenDefined: async () => undefined };
  const globals = {
    window,
    document,
    fetch,
    customElements,
    ResizeObserver,
    CSSStyleSheet,
    setTimeout: (callback, ms) => clock.setTimeout(callback, ms),
    clearTimeout: (id) => clock.clearTimeout(id),
  };
  // eslint-disable-next-line no-new-func
  new Function(...Object.keys(globals), `'use strict';\n${source}`)(...Object.values(globals));

  const page = {
    sender,
    status,
    keep,
    events,
    control,
    clock,
    /** Lets the page's promises run: the app answers its fetches at once */
    async settle() {
      for (let i = 0; i < 30; i += 1) await new Promise((resolve) => setImmediate(resolve));
    },
    /** The clock moves on by [ms]: the page's timers due run, then its promises */
    async tick(ms) {
      clock.run(ms);
      await page.settle();
    },
    /**
     * A rendering update of the web view that lays the element out at [width] x [height] CSS pixels: the element's
     * box changes and each resize observer of the page that watches it is told, in the order they were made
     */
    async render(width, height) {
      sender.box = [width, height];
      for (const observer of [...observers]) {
        if (observer.targets.has(sender)) {
          observer.callback(
            [{ target: sender, contentRect: { width, height }, contentBoxSize: [{ inlineSize: width, blockSize: height }] }],
            observer,
          );
        }
      }
      await page.settle();
    },
    /** What the page posted to the app, of one type */
    posted(type) {
      return events.filter((event) => event.type === type);
    },
    document,
    /** The control that has the focus: the bar's button, a control of the element, or nothing */
    get focused() {
      return focus.active;
    },
    /**
     * A key of the remote pressed on the window (the web view turns the arrows and OK of a remote into ArrowUp... and
     * Enter); whether the page took it from the web view. OK on a focused button is the web view's own activation: a
     * click of the button, as the test plays it.
     */
    press(key) {
      let prevented = false;
      window.fire('keydown', { key, preventDefault: () => { prevented = true; } });
      if (key === 'Enter' && !prevented && focus.active && focus.active.tagName === 'BUTTON' && !focus.active.disabled) {
        focus.active.click();
      }
      return prevented;
    },
  };
  await page.settle();
  return page;
}
