// The guards of tools/patch-dependencies.mjs in the bundled dependencies: put in once, found again on the next run,
// and a dependency whose text changed fails rather than shipping without its guard. The behaviour the guard gives is
// tested with the real Scroller in src/immuch360/plex/screens/PageScroll.test.tsx.

import {test} from 'node:test';
import assert from 'node:assert/strict';
import {mkdirSync, mkdtempSync, readFileSync, writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {dirname, join} from 'node:path';
import {MARK, PATCHES, patchDependencies, patchSource} from './patch-dependencies.mjs';

const [scroll] = PATCHES;
const installed = join(import.meta.dirname, '..', 'node_modules', scroll.file);
/** The file as Enact ships it: the installed one with the guards taken out again */
const shipped = () => {
	let source = readFileSync(installed, 'utf8');
	for (const {find, replace} of scroll.changes) source = source.split(replace).join(find);
	return source;
};

test('the installed @enact/ui scroll hook has every guard (npm ci ran the tool)', () => {
	const {made} = patchSource(readFileSync(installed, 'utf8'), scroll.changes, scroll.file);
	assert.equal(made, 0);
	assert.deepEqual(patchDependencies({check: true}), [`${scroll.file}: guarded (${scroll.why})`]);
});

test('the guards go in once, before the bounds are read, and a second run changes nothing', () => {
	const source = shipped();
	assert.ok(!source.includes(MARK));
	const once = patchSource(source, scroll.changes, scroll.file);
	assert.equal(once.made, 3);
	assert.equal(once.source.split(MARK).length - 1, 3);
	const onScroll = once.source.slice(once.source.indexOf('function onScroll(ev)'));
	assert.ok(onScroll.indexOf('if (!getScrollBounds()) return;') < onScroll.indexOf('setScrollTop(scrollTop)'));
	for (const name of ['setScrollLeft', 'setScrollTop']) {
		const body = once.source.slice(once.source.indexOf(`function ${name}(value)`));
		assert.ok(body.indexOf('if (!bounds) return;') < body.indexOf('bounds.max'), name);
	}
	const twice = patchSource(once.source, scroll.changes, scroll.file);
	assert.equal(twice.made, 0);
	assert.equal(twice.source, once.source);
});

test('a dependency whose text changed, or holds it twice, fails and says which guard', () => {
	const source = shipped();
	assert.throws(() => patchSource(source.replace('function onScroll(ev) {', 'function onScroll(event) {'), scroll.changes, scroll.file), /not there any more.*function onScroll\(ev\)/);
	const twice = source.replace('  function setScrollTop(value) {', '  function setScrollTop(value) {\n    var bounds = getScrollBounds();\n  }\n  function setScrollTop(value) {');
	assert.throws(() => patchSource(twice, scroll.changes, scroll.file), /more than once.*setScrollTop/);
});

test('the tool writes the guarded file in place of a copy, and --check fails on a copy without them', () => {
	const modules = mkdtempSync(join(tmpdir(), 'immuch360-patch-'));
	const path = join(modules, scroll.file);
	mkdirSync(dirname(path), {recursive: true});
	writeFileSync(path, shipped());
	assert.throws(() => patchDependencies({modules, check: true}), /3 of 3 guards missing/);
	assert.deepEqual(patchDependencies({modules}), [`${scroll.file}: 3 guards put in (${scroll.why})`]);
	assert.equal(readFileSync(path, 'utf8').split(MARK).length - 1, 3);
	assert.deepEqual(patchDependencies({modules, check: true}), [`${scroll.file}: guarded (${scroll.why})`]);
});
