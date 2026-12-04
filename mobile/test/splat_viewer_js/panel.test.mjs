// The bar of the page (panel.js): how to move around is a switch of two labelled choices, Turn around and Walk, the
// one in use marked (checked for a screen reader too); a click on a choice asks for that mode, never for the other one
// (build 38 had one button that showed the mode in use and switched to the other one: it read like an action).
import assert from 'node:assert/strict';
import { test } from 'node:test';

/** The few parts of a DOM the panel uses, enough to build it and to click its buttons */
class FakeClassList {
  constructor(node) {
    this.node = node;
  }

  get names() {
    return new Set(this.node.className.split(/\s+/).filter(Boolean));
  }

  set names(names) {
    this.node.className = [...names].join(' ');
  }

  add(...names) {
    this.names = new Set([...this.names, ...names]);
  }

  remove(...names) {
    const kept = this.names;
    for (const name of names) {
      kept.delete(name);
    }
    this.names = kept;
  }

  contains(name) {
    return this.names.has(name);
  }

  toggle(name, force) {
    const on = force ?? !this.contains(name);
    if (on) {
      this.add(name);
    } else {
      this.remove(name);
    }
    return on;
  }
}

class FakeNode {
  constructor(tag) {
    this.tag = tag;
    this.className = '';
    this.children = [];
    this.attributes = {};
    this.listeners = {};
    this.style = { setProperty() {} };
    this.classList = new FakeClassList(this);
    this._text = '';
  }

  get textContent() {
    return this._text + this.children.map((child) => child.textContent).join('');
  }

  set textContent(text) {
    this._text = String(text);
    this.children = [];
  }

  setAttribute(name, value) {
    this.attributes[name] = String(value);
  }

  getAttribute(name) {
    return this.attributes[name] ?? null;
  }

  appendChild(child) {
    this.children.push(child);
    return child;
  }

  replaceChildren(...children) {
    this._text = '';
    this.children = children;
  }

  addEventListener(type, listener) {
    (this.listeners[type] ??= []).push(listener);
  }

  click() {
    for (const listener of this.listeners.click ?? []) {
      listener({ stopPropagation() {}, preventDefault() {} });
    }
  }

  /** Every node under this one, this one first */
  *all() {
    yield this;
    for (const child of this.children) {
      yield* child.all();
    }
  }
}

globalThis.document = {
  documentElement: new FakeNode('html'),
  title: '',
  createElement: (tag) => new FakeNode(tag),
  createElementNS: (_, tag) => new FakeNode(tag),
};

const { createPanel } = await import('../../assets/splat_viewer/panel.js');

function makePanel() {
  const asked = [];
  const root = new FakeNode('body');
  const session = {
    texts: { modeWalk: 'Walk', modeOrbit: 'Turn around' },
    locale: 'en',
    theme: { dark: true },
    scene: { name: 'moped_splat.spz' },
  };
  const noop = () => {};
  const panel = createPanel(root, session, {
    back: noop,
    reset: noop,
    upright: noop,
    mode: (wanted) => asked.push(wanted),
    gyroscope: noop,
    info: noop,
    help: noop,
    save: noop,
  });
  const choice = (name) => [...root.all()].find((node) => node.classList.contains(`tool-${name}`));
  const group = [...root.all()].find((node) => node.getAttribute('role') === 'radiogroup');
  return { panel, asked, choice, group };
}

test('the way to move around is a switch of two labelled choices, Turn around and Walk', () => {
  const { choice, group } = makePanel();
  assert.ok(group, 'a group of choices');
  const orbit = choice('orbit');
  const walk = choice('walk');
  assert.ok(orbit && walk, 'both choices are in the bar');
  assert.equal(orbit.textContent, 'Turn around');
  assert.equal(walk.textContent, 'Walk');
  assert.ok(group.children.includes(orbit) && group.children.includes(walk));
  for (const node of [orbit, walk]) {
    assert.equal(node.getAttribute('role'), 'radio');
  }
});

test('the mode in use is the one marked, and both labels stay', () => {
  const { panel, choice } = makePanel();
  panel.setMode(false);
  assert.ok(choice('orbit').classList.contains('on'));
  assert.equal(choice('orbit').getAttribute('aria-checked'), 'true');
  assert.ok(!choice('walk').classList.contains('on'));
  assert.equal(choice('walk').getAttribute('aria-checked'), 'false');
  panel.setMode(true);
  assert.ok(choice('walk').classList.contains('on'));
  assert.equal(choice('walk').getAttribute('aria-checked'), 'true');
  assert.ok(!choice('orbit').classList.contains('on'));
  assert.equal(choice('orbit').getAttribute('aria-checked'), 'false');
  assert.equal(choice('orbit').textContent, 'Turn around');
  assert.equal(choice('walk').textContent, 'Walk');
});

test('a click on a choice asks for that mode, also when it is the one in use', () => {
  const { panel, asked, choice } = makePanel();
  panel.setMode(false);
  choice('walk').click();
  choice('orbit').click();
  panel.setMode(true);
  choice('walk').click();
  assert.deepEqual(asked, ['walk', 'orbit', 'walk']);
});
