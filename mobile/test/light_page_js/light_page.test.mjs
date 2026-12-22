// The page of Send by light (assets/light_page/light.js) in Node: when VORQALUX's element gets the file. The element
// plans its frame when it takes the file, on the area its own ResizeObserver measured, and that observer answers only
// at a rendering update of the web view. On the iOS 16.4 simulator (follow-up of 21 December 2026, the floor jobs of
// runs 50781959820 and 50793222771), the page read and prepared the file before the web view's first rendering update:
// the element planned on "surface 1 × 1 px", then planned again at its first resize; in the floor jobs of runs
// 50724533118 and 50760855751 no second plan came in two minutes. The page now hands the file over once a rendering
// update gave the element its box.
import assert from 'node:assert/strict';
import { test } from 'node:test';

import { loadPage } from './fake_page.mjs';

test('the file goes to the element only once a rendering update gave the element its box', async () => {
  const page = await loadPage();
  // The app's texts, the file, the element defined: still no rendering update, so the element has measured nothing
  assert.equal(page.status.textContent, 'Swipe down to close. photo.jpg');
  assert.deepEqual(page.sender.given, []);
  await page.tick(2000);
  assert.deepEqual(page.sender.given, [], 'no file before the element has a size, however long');
  await page.render(414, 688);
  assert.equal(page.sender.given.length, 1);
  assert.equal(page.sender.given[0].name, 'photo.jpg');
  assert.deepEqual(page.posted('error'), []);
});

test('a box too small to hold a frame is not a size yet; the next one is', async () => {
  const page = await loadPage();
  await page.render(0, 0);
  await page.render(1, 1);
  assert.deepEqual(page.sender.given, []);
  await page.render(1280, 672);
  assert.equal(page.sender.given.length, 1);
});

test('no size within 10 s: an error line says so, then the element gets the file anyway (it plans at its resize)', async () => {
  const page = await loadPage();
  await page.tick(9900);
  assert.deepEqual(page.sender.given, []);
  await page.tick(200);
  const errors = page.posted('error');
  assert.equal(errors.length, 1);
  assert.equal(errors[0].where, 'size');
  assert.match(errors[0].message, /no size .* 10 s/);
  assert.equal(page.sender.given.length, 1);
  // A rendering update after that changes nothing here: the element plans again on its own resize
  await page.render(414, 688);
  assert.equal(page.sender.given.length, 1);
  assert.equal(page.posted('error').length, 1);
});

test('the element sized before the file came: the file goes at once', async () => {
  const page = await loadPage();
  await page.render(414, 688);
  await page.settle();
  assert.equal(page.sender.given.length, 1);
  assert.equal(page.posted('prepared').length, 1);
});

test('a plan that fails says whether the element had a size, and its box, for the next failure', async () => {
  const page = await loadPage();
  await page.render(414, 688);
  page.sender.emit('plan', { ok: false, message: 'surface 398 × 1 px trop petite' });
  page.sender.emit('plan', { ok: true, frameWidth: 1226, frameHeight: 1952 });
  await page.settle();
  const plans = page.posted('plan');
  assert.equal(plans.length, 2);
  assert.equal(plans[0].ok, false);
  assert.equal(plans[0].sized, true);
  assert.deepEqual(plans[0].box, [414, 688]);
  // A plan that holds goes to the app as the element gave it
  assert.deepEqual(plans[1], { type: 'plan', ok: true, frameWidth: 1226, frameHeight: 1952 });
});
