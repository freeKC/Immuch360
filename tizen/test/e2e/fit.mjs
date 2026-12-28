// The check that no text of the app's own interface is cut or off the screen, run in the page by the end to end tests
// of the Samsung TV app (run.mjs in English, labels.mjs in each language and at each screen size).
//
// The app's own texts are told from the user's (titles of photos, albums, films) by the app's messages: an element is
// checked when its text is one of the messages of the language in use (or its English one, which the app falls back
// to), a {placeholder} matching any text. Such an element fails when, on the screen:
// * its text, laid out on its lines, is wider than the room inside a box that holds it and nothing else (or taller by
//   more than half a line where that box clips): cut with an ellipsis, rolled by a marquee only while it has the
//   focus, or spilling out of its column;
// * its text reaches past the left or the right edge of the screen's safe area (the 20 px of --overscan that the
//   pages keep clear, as LG asks);
// * it is the placeholder of an empty field and does not fit in it;
// and the side menu fails when its entries do not all fit in its height. An element off the screen as a whole (a page
// kept aside, a row scrolled away) or under a layer (a viewer, a player, a popup) is not looked at. tileCheck adds one
// check of the user's texts: a name in a grid of tiles stays within its tile.

import {readFileSync, readdirSync} from 'node:fs';
import {join} from 'node:path';

/** The messages the package's app shows in a locale: those of its locale file, the English ones for the rest */
export function messagesFor(wgt, english, locale) {
	const folder = join(wgt, 'i18n');
	const files = readdirSync(folder).filter((name) => name.endsWith('.json'));
	// The keys the app uses are the ones its locale files carry (tools/build-i18n.mjs writes only those)
	const keys = new Set();
	for (const name of files) for (const key of Object.keys(JSON.parse(readFileSync(join(folder, name), 'utf8')))) keys.add(key);
	const own = locale === 'en' ? {} : JSON.parse(readFileSync(join(folder, `${locale}.json`), 'utf8'));
	const out = new Set();
	for (const key of keys) {
		if (typeof own[key] === 'string') out.add(own[key]);
		if (typeof english[key] === 'string') out.add(english[key]);
	}
	return [...out];
}

/**
 * A message as a pattern of a whole text: {name} and {count, plural, ...} match anything, a run of spaces any run of
 * spaces, the rest as it is; null for a message that is only a placeholder or a letter or two, which would take in
 * the user's texts too. Plain ES5: it runs in the page (fitCheck) as well as here.
 */
export function messagePattern(message) {
	var out = '';
	var literal = 0;
	for (var i = 0; i < message.length; i++) {
		var c = message.charAt(i);
		if (c === '{') {
			var depth = 1;
			while (depth > 0 && ++i < message.length) {
				if (message.charAt(i) === '{') depth++;
				else if (message.charAt(i) === '}') depth--;
			}
			out += '[\\s\\S]*?';
		} else if (/\s/.test(c)) {
			if (out.slice(-3) !== '\\s+') out += '\\s+';
		} else {
			out += c.replace(/[.*+?^$|()[\]\\]/g, '\\$&');
			literal++;
		}
	}
	return literal >= 2 ? new RegExp('^' + out + '$') : null;
}

/**
 * The expression that runs the check in the page: a list of problems, empty when every text fits. vertical: the page
 * does not scroll (the Welcome page, the sign in form, a layer), so a text past its top or bottom edge cannot be seen
 * either.
 */
export const fitCheck = (messages, {vertical = false} = {}) => `(function (messages, vertical) {
	var pattern = ${messagePattern.toString()};
	var patterns = [];
	for (var m = 0; m < messages.length; m++) {
		var p = pattern(messages[m].trim());
		if (p) patterns.push(p);
	}
	var collapse = function (text) { return text.replace(/\\s+/g, ' ').trim(); };
	var ours = function (text) {
		for (var i = 0; i < patterns.length; i++) if (patterns[i].test(text)) return true;
		return false;
	};
	var W = window.innerWidth;
	var H = window.innerHeight;
	// The safe area of a TV screen, which the pages keep clear (--overscan of webos/src/styles/tokens.less, LG's 20 px),
	// read inside the app, whose root carries the class of the screen type that sets it at 1280 x 720
	var host = document.querySelector('#root > *') || document.body;
	var probe = document.createElement('div');
	probe.style.cssText = 'position:absolute;visibility:hidden;width:var(--overscan, 0px)';
	host.appendChild(probe);
	var SAFE = probe.getBoundingClientRect().width;
	host.removeChild(probe);
	var shown = function (r) { return r.width > 0 && r.height > 0 && r.right > 0 && r.left < W && r.bottom > 0 && r.top < H; };
	var visible = function (e) {
		for (var a = e; a && a.nodeType === 1; a = a.parentNode) {
			var s = getComputedStyle(a);
			if (s.display === 'none' || s.visibility === 'hidden' || s.opacity === '0') return false;
		}
		return true;
	};
	var box = function (r) { return [Math.round(r.left), Math.round(r.top), Math.round(r.right), Math.round(r.bottom)]; };
	var problems = [];
	var seen = {};
	var add = function (text, why, r) {
		var id = text + '|' + why;
		if (seen[id]) return;
		seen[id] = true;
		problems.push({text: text.slice(0, 160), why: why, box: box(r)});
	};
	var all = document.body.querySelectorAll('*');
	for (var i = 0; i < all.length; i++) {
		var e = all[i];
		if (e.tagName === 'SCRIPT' || e.tagName === 'STYLE') continue;
		var own = false;
		for (var n = e.firstChild; n; n = n.nextSibling) if (n.nodeType === 3 && n.nodeValue.trim()) own = true;
		if (!own) continue;
		var text = collapse(e.textContent);
		if (!ours(text)) continue;
		var range = document.createRange();
		range.selectNodeContents(e);
		var r = range.getBoundingClientRect();
		if (!shown(r) || !visible(e)) continue;
		// Under a layer (a viewer, a player, a popup over the page): not seen, not looked at. Asked at the middle of what
		// shows of the element's own box, within the screen and the boxes that clip it, not of its text, which a cut text
		// reaches past
		var eb = e.getBoundingClientRect();
		var seenBox = {left: Math.max(eb.left, 0), top: Math.max(eb.top, 0), right: Math.min(eb.right, W), bottom: Math.min(eb.bottom, H)};
		for (var c = e.parentNode; c && c.nodeType === 1 && c !== document.body; c = c.parentNode) {
			var cs = getComputedStyle(c);
			if (cs.overflowX === 'visible' && cs.overflowY === 'visible') continue;
			var cb = c.getBoundingClientRect();
			seenBox = {left: Math.max(seenBox.left, cb.left), top: Math.max(seenBox.top, cb.top), right: Math.min(seenBox.right, cb.right), bottom: Math.min(seenBox.bottom, cb.bottom)};
		}
		if (seenBox.right <= seenBox.left || seenBox.bottom <= seenBox.top) continue;
		var hit = document.elementFromPoint((seenBox.left + seenBox.right) / 2, (seenBox.top + seenBox.bottom) / 2);
		if (hit && hit !== e && !e.contains(hit) && !hit.contains(e)) continue;
		if (r.right > W - SAFE + 1) add(text, 'past the right edge of the safe area of the screen (' + Math.round(r.right) + ' of ' + Math.round(W - SAFE) + ')', r);
		if (r.left < SAFE - 1) add(text, 'past the left edge of the safe area of the screen', r);
		if (vertical && r.bottom > H - SAFE + 1) add(text, 'past the bottom edge of the safe area of the screen (' + Math.round(r.bottom) + ' of ' + Math.round(H - SAFE) + ')', r);
		if (vertical && r.top < SAFE - 1) add(text, 'past the top edge of the safe area of the screen', r);
		// The boxes that hold this text and nothing else, the element and its parents of the same text: the text laid out
		// on its lines (the range, which an ellipsis or a clip does not shorten) against the room inside each box. Not
		// scrollWidth alone: the focus frame of a Sandstone button reaches a few pixels past its box, its label does not.
		for (var b = e; b && b !== document.body && collapse(b.textContent) === text; b = b.parentNode) {
			if (b.clientWidth === 0 && b.clientHeight === 0) continue;
			var style = getComputedStyle(b);
			var room = b.clientWidth - parseFloat(style.paddingLeft) - parseFloat(style.paddingRight);
			if (r.width > room + 1) {
				add(text, (style.overflowX === 'visible' ? 'runs out of its box' : 'cut in its box') + ' (' + Math.round(r.width) + ' for ' + Math.round(room) + ')', b.getBoundingClientRect());
				break;
			}
			// A text cut at the bottom (lines clamped): more than half a line, so that the ink of a letter below its line
			// box is not taken for one
			var high = b.clientHeight - parseFloat(style.paddingTop) - parseFloat(style.paddingBottom);
			if (style.overflowY !== 'visible' && r.height > high + parseFloat(style.fontSize) / 2) {
				add(text, 'cut at the bottom of its box (' + Math.round(r.height) + ' for ' + Math.round(high) + ')', b.getBoundingClientRect());
				break;
			}
		}
	}
	// The placeholder of an empty field, measured in the field's font
	var canvas = document.createElement('canvas').getContext('2d');
	var fields = document.querySelectorAll('input[placeholder], textarea[placeholder]');
	for (var f = 0; f < fields.length; f++) {
		var field = fields[f];
		var hint = collapse(field.getAttribute('placeholder') || '');
		if (field.value || !hint || !ours(hint)) continue;
		var fr = field.getBoundingClientRect();
		if (!shown(fr) || !visible(field)) continue;
		var fs = getComputedStyle(field);
		canvas.font = fs.fontStyle + ' ' + fs.fontWeight + ' ' + fs.fontSize + ' ' + fs.fontFamily;
		var room = field.clientWidth - parseFloat(fs.paddingLeft) - parseFloat(fs.paddingRight);
		var width = canvas.measureText(hint).width;
		if (width > room + 1) add(hint, 'placeholder wider than its field (' + Math.round(width) + ' for ' + Math.round(room) + ')', fr);
	}
	// The side menu: every entry within its height
	var rail = document.getElementById('navigation-rail');
	if (rail && shown(rail.getBoundingClientRect()) && rail.scrollHeight > rail.clientHeight + 1) {
		add(collapse(rail.textContent), 'the side menu is taller than the screen (' + rail.scrollHeight + ' for ' + rail.clientHeight + ')', rail.getBoundingClientRect());
	}
	return problems;
})(${JSON.stringify(messages)}, ${vertical ? 'true' : 'false'})`;

/**
 * The expression of a second check, for the user's texts in a grid of tiles, which fitCheck leaves out: every line of
 * text in a tile (the element of the selector, or its first child, the tile itself, which grows when it has the focus)
 * stays within the tile's left and right edges, so that a long name with no space (a Plex library called
 * "Photos_2019_Vacances_Bretagne...") is not drawn over the tile beside it. expected: a text that one of the tiles must
 * hold, so that the check does not pass on a page without it.
 */
export const tileCheck = (selector, expected) => `(function (selector, expected) {
	var problems = [];
	var found = false;
	var box = function (r) { return [Math.round(r.left), Math.round(r.top), Math.round(r.right), Math.round(r.bottom)]; };
	var tiles = document.querySelectorAll(selector);
	for (var i = 0; i < tiles.length; i++) {
		var tile = tiles[i].firstElementChild || tiles[i];
		var tb = tile.getBoundingClientRect();
		if (tb.width === 0) continue;
		var walker = document.createTreeWalker(tile, NodeFilter.SHOW_TEXT, null, false);
		for (var n = walker.nextNode(); n; n = walker.nextNode()) {
			var text = n.nodeValue.replace(/\\s+/g, ' ').trim();
			if (!text) continue;
			if (expected && text.indexOf(expected) >= 0) found = true;
			var range = document.createRange();
			range.selectNodeContents(n);
			// What shows of the text: a box between it and the tile that clips it (an ellipsis) keeps it inside
			var left = -Infinity;
			var right = Infinity;
			for (var c = n.parentNode; c && c !== tile.parentNode; c = c.parentNode) {
				if (getComputedStyle(c).overflowX === 'visible') continue;
				var cb = c.getBoundingClientRect();
				left = Math.max(left, cb.left);
				right = Math.min(right, cb.right);
			}
			var lines = range.getClientRects();
			for (var l = 0; l < lines.length; l++) {
				var r = lines[l];
				if (r.width === 0) continue;
				var from = Math.max(r.left, left);
				var to = Math.min(r.right, right);
				if (from < tb.left - 1 || to > tb.right + 1) {
					problems.push({text: text.slice(0, 160), why: 'runs out of its tile (x ' + Math.round(from) + ' to ' + Math.round(to) + ', the tile ' + Math.round(tb.left) + ' to ' + Math.round(tb.right) + ')', box: box(r)});
					break;
				}
			}
		}
	}
	if (expected && !found) problems.push({text: expected, why: 'is in no tile of the page', box: [0, 0, 0, 0]});
	return problems;
})(${JSON.stringify(selector)}, ${JSON.stringify(expected ?? null)})`;
