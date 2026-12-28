#!/usr/bin/env node
// Guards in the code of a bundled dependency, applied to node_modules before the bundle or the tests are made.
//
//   node tools/patch-dependencies.mjs           applies them (npm ci runs it as postinstall; pack, pack-p, serve, watch
//                                               and test run it again, so --ignore-scripts does not ship without them)
//   node tools/patch-dependencies.mjs --check   fails when one is missing, changes nothing
//
// One guard today. Enact's scroll hook (@enact/ui/useScroll/useScroll.js, the Scroller of every page of the app in its
// "native" mode) listens for the scroll events of the page's content in a passive effect, and reads the content's
// bounds through a handle React lets go of in the commit before that effect is cleaned up. A scroll event queued on
// the content of a page that has just closed then reads the bounds of nothing: "Cannot read property 'maxTop' of
// undefined" (the Chromium 76 end to end run of tizen-v0.5.0, 1 Dec 2026, attempt 1; onScroll then setScrollTop in the
// stack). Enact 4.9.8 and 5.7.1 read them the same way. The guard drops such an event, and keeps setScrollLeft and
// setScrollTop from reading bounds that are not there. Each guard names the text it replaces: when an update of the
// dependency changes that text, this fails and says so, rather than shipping without the guard.
//
// Plain Node, built in modules only. Writes through a temporary file and a rename.

import {existsSync, readFileSync, renameSync, writeFileSync} from 'node:fs';
import {dirname, join, resolve} from 'node:path';
import {fileURLToPath, pathToFileURL} from 'node:url';

const WEBOS = resolve(dirname(fileURLToPath(import.meta.url)), '..');

/** The mark every guard carries, so that a second run knows it is there */
export const MARK = 'Immuch360 guard';

/** The guards: a file under node_modules, and for each change the text found and the text put in its place */
export const PATCHES = [
	{
		file: '@enact/ui/useScroll/useScroll.js',
		why: 'a scroll event of a page that has just closed (maxTop of undefined)',
		changes: [
			{
				find: `  function onScroll(ev) {
    var _ev$target = ev.target,`,
				replace: `  function onScroll(ev) {
    // ${MARK} (webos/tools/patch-dependencies.mjs): the content of a page that has just closed has no bounds
    if (!getScrollBounds()) return;
    var _ev$target = ev.target,`,
			},
			{
				find: `  function setScrollLeft(value) {
    var bounds = getScrollBounds();
`,
				replace: `  function setScrollLeft(value) {
    var bounds = getScrollBounds();
    // ${MARK}
    if (!bounds) return;
`,
			},
			{
				find: `  function setScrollTop(value) {
    var bounds = getScrollBounds();
`,
				replace: `  function setScrollTop(value) {
    var bounds = getScrollBounds();
    // ${MARK}
    if (!bounds) return;
`,
			},
		],
	},
];

/**
 * [source] with the [changes] made; throws when a change finds neither its text nor its guard, or its text more than
 * once. Returns the new source and how many changes were made (0 when all were there already).
 */
export function patchSource(source, changes, name = 'the file') {
	let out = source;
	let made = 0;
	for (const {find, replace} of changes) {
		if (out.includes(replace)) continue;
		const at = out.indexOf(find);
		if (at < 0) throw new Error(`${name}: the text a guard replaces is not there any more (the dependency changed?): ${JSON.stringify(find.split('\n')[0].trim())}`);
		if (out.indexOf(find, at + 1) >= 0) throw new Error(`${name}: the text a guard replaces is there more than once: ${JSON.stringify(find.split('\n')[0].trim())}`);
		out = out.slice(0, at) + replace + out.slice(at + find.length);
		made++;
	}
	return {source: out, made};
}

/** Applies the guards to [modules], or with [check] only says which are missing; returns one line per file */
export function patchDependencies({modules = join(WEBOS, 'node_modules'), check = false, patches = PATCHES} = {}) {
	const lines = [];
	for (const patch of patches) {
		const path = join(modules, patch.file);
		if (!existsSync(path)) throw new Error(`${patch.file} is not installed: run npm ci first`);
		const before = readFileSync(path, 'utf8');
		const {source, made} = patchSource(before, patch.changes, patch.file);
		if (made === 0) {
			lines.push(`${patch.file}: guarded (${patch.why})`);
			continue;
		}
		if (check) throw new Error(`${patch.file}: ${made} of ${patch.changes.length} guards missing (${patch.why}): run node tools/patch-dependencies.mjs`);
		const temporary = `${path}.immuch360-tmp`;
		writeFileSync(temporary, source);
		renameSync(temporary, path);
		lines.push(`${patch.file}: ${made} guards put in (${patch.why})`);
	}
	return lines;
}

function main(args) {
	try {
		for (const line of patchDependencies({check: args.includes('--check')})) console.log(`[patch-dependencies] ${line}`);
	} catch (error) {
		console.error(`[patch-dependencies] FAILED: ${error.message}`);
		process.exit(1);
	}
}

if (process.argv[1] && import.meta.url === pathToFileURL(resolve(process.argv[1])).href) main(process.argv.slice(2));
