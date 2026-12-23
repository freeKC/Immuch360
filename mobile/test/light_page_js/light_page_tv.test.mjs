// The page of Send by light on a TV (lot VQ-TV-SEND), in Node: the remote is the only way in. The page keeps to the
// TV's safe area, hides the element's "Choose another file" (a TV has no files of its own to choose), rings the focus
// for a room away, gives the focus to the button the element offers next once it is enabled, moves it with the arrows
// through the bar's button and the element's controls (Left and Right on a speed left to the web view, which chooses
// the other one), never clicks anything itself, and tells the app at each plan what the web view gives the page. Without `tv` in light.json (phones, tablets, computers) nothing of it happens.
import assert from 'node:assert/strict';
import { test } from 'node:test';

import { Control, loadPage } from './fake_page.mjs';

/** The element's controls in its ready panel, as vorqalux-sender.js renders them: Stop hidden in its bar, the two
 * speed choices, Start (disabled for a second), "Choose another file", the hidden file input */
function readyPanel({ startEnabled = false } = {}) {
  return {
    stop: new Control({ className: 'stop', hidden: true }),
    fs: new Control({ className: 'fs', hidden: true }),
    standard: new Control({ tag: 'INPUT', type: 'radio' }),
    fast: new Control({ tag: 'INPUT', type: 'radio' }),
    start: new Control({ act: 'start', disabled: !startEnabled }),
    choose: new Control({ act: 'choose', className: 'secondary' }),
    file: new Control({ tag: 'INPUT', type: 'file', hidden: true }),
  };
}

function shown(panel) {
  return [panel.stop, panel.fs, panel.standard, panel.fast, panel.start, panel.choose, panel.file];
}

test('a TV: the page in the safe area, the chooser hidden and the focus rings in the element', async () => {
  const page = await loadPage({ texts: { tv: true } });
  assert.equal(page.document.documentElement.getAttribute('data-tv'), '');
  const sheets = page.sender.shadowRoot.adoptedStyleSheets;
  assert.equal(sheets.length, 2, "the element's own sheet kept, the TV's added after it");
  assert.deepEqual(sheets[0], { element: true });
  assert.match(sheets[1].text, /\[data-act="choose"\] \{ display: none !important; \}/);
  assert.match(sheets[1].text, /focus-visible/);
});

test('a TV: Start takes the focus once the element enables it, never before, and OK presses it', async () => {
  const page = await loadPage({ texts: { tv: true } });
  await page.render(864, 438);
  const panel = readyPanel();
  page.sender.show(shown(panel));
  page.sender.emit('state', { state: 'ready' });
  await page.settle();
  assert.equal(page.focused, null, 'Start is not enabled yet: the focus waits for it');
  assert.equal(page.document.activeElement, page.document.body, "the web view's focus rests on the body meanwhile");
  panel.start.disabled = false;
  await page.tick(500);
  assert.equal(page.focused, panel.start, 'the next look of the page (its 500 ms poll) gives it the focus');
  assert.equal(page.press('Enter'), false, "OK is left to the web view: the element's Start takes only a real press");
  assert.equal(panel.start.clicks, 1);
});

test('a TV: the arrows go through the controls in order, past nothing hidden, never to the chooser', async () => {
  const page = await loadPage({ texts: { tv: true } });
  await page.render(864, 438);
  const panel = readyPanel({ startEnabled: true });
  page.sender.show(shown(panel));
  page.sender.emit('state', { state: 'ready' });
  await page.settle();
  assert.equal(page.focused, panel.start);
  assert.equal(page.press('ArrowRight'), true, 'taken from the web view, which would scroll');
  assert.equal(page.focused, panel.start, 'the last control: the focus stays, it never leaves the page');
  assert.equal(page.press('ArrowUp'), true);
  assert.equal(page.focused, panel.fast);
  page.press('ArrowUp');
  assert.equal(page.focused, panel.standard);
  page.press('ArrowUp');
  assert.equal(page.focused, panel.standard, "the first control (Stop and Keep sending are hidden while it is ready)");
  page.press('ArrowDown');
  assert.equal(page.focused, panel.fast);
  // Left and Right on a speed are the web view's: they choose the other speed, as for any group of radio buttons; the
  // page clicks nothing itself
  assert.equal(page.press('ArrowLeft'), false);
  assert.equal(page.press('ArrowRight'), false);
  assert.equal(page.press('Enter'), false);
  assert.equal(panel.fast.clicks, 0);
  page.press('ArrowDown');
  assert.equal(page.focused, panel.start);
  page.press('ArrowDown');
  assert.equal(page.focused, panel.start, 'never to "Choose another file"');
  assert.equal(panel.choose.clicks, 0);
});

test('a TV: while it sends Stop has the focus, Up reaches Keep sending, and Stop takes it back once Keep is gone', async () => {
  const page = await loadPage({ texts: { tv: true } });
  await page.render(864, 438);
  const panel = readyPanel({ startEnabled: true });
  page.sender.show(shown(panel));
  page.sender.emit('state', { state: 'ready' });
  await page.settle();
  // Start pressed: the element hides its panel, shows its Stop and focuses it
  for (const control of [panel.standard, panel.fast, panel.start, panel.choose]) control.rendered = false;
  panel.stop.hidden = false;
  panel.stop.focus();
  page.sender.emit('state', { state: 'sending' });
  page.control.remaining = 300;
  await page.tick(500);
  assert.equal(page.keep.hidden, false, 'the countdown offers Keep sending');
  assert.equal(page.focused, panel.stop);
  page.press('ArrowUp');
  assert.equal(page.focused, page.keep);
  page.press('Enter');
  assert.equal(page.keep.clicks, 1);
  assert.deepEqual(page.posted('keep').length, 1);
  await page.settle();
  assert.equal(page.keep.hidden, true, 'sending until stopped: no Keep any more');
  assert.equal(page.focused, panel.stop, 'the focus never stays on a hidden button');
  page.press('Enter');
  assert.equal(panel.stop.clicks, 1);
});

test('a TV: after a stop, "Start again" takes the focus once the element enables it', async () => {
  const page = await loadPage({ texts: { tv: true } });
  await page.render(864, 438);
  const stop = new Control({ className: 'stop', hidden: true });
  const resume = new Control({ act: 'resume', disabled: true });
  const choose = new Control({ act: 'choose', className: 'secondary', disabled: true });
  page.sender.show([stop, resume, choose]);
  page.sender.emit('state', { state: 'stopped' });
  await page.tick(500);
  assert.equal(page.focused, null);
  resume.disabled = false;
  choose.disabled = false;
  await page.tick(500);
  assert.equal(page.focused, resume);
  page.press('ArrowDown');
  assert.equal(page.focused, resume, 'the chooser is no way to go');
});

test('a TV: every plan tells the web view size, its pixel ratio and the element box', async () => {
  const page = await loadPage({ texts: { tv: true }, screen: { width: 960, height: 540, dpr: 2 } });
  await page.render(864, 438);
  page.sender.emit('plan', { ok: true, frameWidth: 1712, frameHeight: 860, module: 16 });
  await page.settle();
  const [plan] = page.posted('plan');
  assert.deepEqual(plan, {
    type: 'plan',
    ok: true,
    frameWidth: 1712,
    frameHeight: 860,
    module: 16,
    view: { cssWidth: 960, cssHeight: 540, dpr: 2, boxWidth: 864, boxHeight: 438 },
  });
});

test('not a TV: the arrows and OK are left to the web view, nothing focused, the page as before', async () => {
  const page = await loadPage();
  await page.render(414, 688);
  const panel = readyPanel({ startEnabled: true });
  page.sender.show(shown(panel));
  page.sender.emit('state', { state: 'ready' });
  await page.tick(500);
  assert.equal(page.document.documentElement.getAttribute('data-tv'), null);
  assert.equal(page.sender.shadowRoot.adoptedStyleSheets.length, 1);
  assert.equal(page.focused, null, 'no focus given');
  assert.equal(page.press('ArrowDown'), false);
  assert.equal(page.focused, null);
  panel.fast.focus();
  assert.equal(page.press('Enter'), false);
  assert.equal(panel.fast.clicks, 0);
  page.sender.emit('plan', { ok: true, frameWidth: 1226, frameHeight: 1952 });
  await page.settle();
  assert.deepEqual(page.posted('plan')[0], { type: 'plan', ok: true, frameWidth: 1226, frameHeight: 1952 });
});
