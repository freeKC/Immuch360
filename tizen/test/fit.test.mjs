// The check of the end to end tests that no text of the app is cut or off the screen (tizen/test/e2e/fit.mjs): which
// texts it takes for the app's own, from the messages of the package's locale files.
//
//   node --test tizen/test/*.test.mjs

import {after, describe, test} from 'node:test';
import assert from 'node:assert/strict';
import {mkdirSync, mkdtempSync, rmSync, writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {fitCheck, messagePattern, messagesFor, tileCheck} from './e2e/fit.mjs';
import fakePlex from '../../webos/test/fakes/fake-plex.cjs';

const scratch = mkdtempSync(join(tmpdir(), 'immuch360-tizen-fit-'));
after(() => rmSync(scratch, {recursive: true, force: true}));

describe('a message as the pattern of a whole text', () => {
	test('a placeholder takes any text, the rest stays as it is', () => {
		const films = messagePattern('{count} films');
		assert.ok(films.test('39 films'));
		assert.ok(!films.test('39 films in all'));
		assert.ok(messagePattern('Order: {order}').test('Order: Year, newest first'));
	});

	test('a plural block is one placeholder, whatever its braces hold', () => {
		const pattern = messagePattern('{count, plural, one {# item} other {# items}} in {name}');
		assert.ok(pattern.test('5 items in Sunflowers'));
		assert.ok(!pattern.test('5 items of Sunflowers'));
	});

	test('a run of spaces takes the spaces and line breaks of the page', () => {
		const shares = messagePattern('Network shares');
		assert.ok(shares.test('Network shares'));
		assert.ok(shares.test('Network\n  shares'));
		assert.ok(!shares.test('Networkshares'));
	});

	test('the signs of a pattern are taken as they are', () => {
		const pattern = messagePattern('What? (1+1) [x] a.b $5 ^ | \\');
		assert.ok(pattern.test('What? (1+1) [x] a.b $5 ^ | \\'));
		assert.ok(!pattern.test('What (11) x aXb 5'));
	});

	test('a message of a placeholder alone or of one letter takes in nothing, not the user\'s texts', () => {
		assert.equal(messagePattern('{name}'), null);
		assert.equal(messagePattern('{count, plural, one {# film} other {# films}}'), null);
		assert.equal(messagePattern('A'), null);
		assert.ok(messagePattern('OK').test('OK'));
	});
});

describe('the messages of a locale in the package', () => {
	const wgt = join(scratch, 'wgt');
	mkdirSync(join(wgt, 'i18n'), {recursive: true});
	writeFileSync(join(wgt, 'i18n', 'fr.json'), JSON.stringify({network_shares: 'Partages réseau'}));
	writeFileSync(join(wgt, 'i18n', 'de.json'), JSON.stringify({about: 'Über Immich'}));
	const english = {network_shares: 'Network shares', about: 'About', unused: 'A key the app does not use'};

	test('its own texts and the English ones it falls back to, for the keys the package carries only', () => {
		assert.deepEqual(messagesFor(wgt, english, 'fr').sort(), ['About', 'Network shares', 'Partages réseau']);
		assert.deepEqual(messagesFor(wgt, english, 'en').sort(), ['About', 'Network shares']);
	});

	test('the expression of the page carries them and the pattern function', () => {
		const expression = fitCheck(['Network shares'], {vertical: true});
		assert.ok(expression.includes('"Network shares"'));
		assert.ok(expression.includes('function messagePattern'));
		assert.ok(expression.trim().endsWith('true)'));
		// It parses as plain script, as an old engine of a TV reads it
		assert.doesNotThrow(() => new Function(`return ${expression};`));
	});
});

describe('the check of the names in a grid of tiles', () => {
	test('its expression carries the selector and the name to find, and parses as plain script', () => {
		const expression = tileCheck('[data-plex-key^="section:"]', 'Photos_2019');
		assert.ok(expression.includes(JSON.stringify('[data-plex-key^="section:"]')));
		assert.ok(expression.includes('"Photos_2019"'));
		assert.ok(expression.trim().endsWith('"Photos_2019")'));
		assert.doesNotThrow(() => new Function(`return ${expression};`));
		assert.ok(tileCheck('.tile').trim().endsWith(', null)'));
	});

	test('the fake Plex names a library as asked, and the others as its fixture', () => {
		const titles = (fake) => {
			const answer = fake.handle('GET', '/library/sections', {'X-Plex-Token': fakePlex.SERVER_TOKEN});
			return JSON.parse(answer.body).MediaContainer.Directory.map((d) => d.title);
		};
		assert.deepEqual(titles(fakePlex.createFakePlex()), ['Movies', 'Photos', 'Series', 'Music']);
		assert.deepEqual(titles(fakePlex.createFakePlex({sectionTitles: {2: 'Photos_2019_Vacances'}})), ['Movies', 'Photos_2019_Vacances', 'Series', 'Music']);
	});
});
