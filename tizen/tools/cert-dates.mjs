#!/usr/bin/env node
// Immuch360 for Samsung TVs: the end dates of the certificates that sign the .wgt in CI.
//
//   node tizen/tools/cert-dates.mjs [--now 2032-10-01T00:00:00Z] <what it is>=<PEM file> ...
//
// Says the date of every certificate of the files and which one ends first, warns WARN_DAYS before an end (an annotation
// of the run on GitHub) and exits 1 once one has passed. --now gives the moment to check for, for the tests; the clock
// otherwise. Plain Node, built in modules only.

import {X509Certificate} from 'node:crypto';
import {readFileSync} from 'node:fs';
import {resolve} from 'node:path';
import {pathToFileURL} from 'node:url';

/** Three months: the 45 days of before went by unread on green runs at the end of 2026 */
export const WARN_DAYS = 90;
const DAY = 86400000;

/** The certificates of a PEM file: {name, end, endText} */
export function certificatesOf(pem) {
	const blocks = pem.match(/-----BEGIN CERTIFICATE-----[\s\S]+?-----END CERTIFICATE-----/g);
	if (!blocks) throw new Error('no certificate');
	return blocks.map((block) => {
		const certificate = new X509Certificate(block);
		const end = new Date(certificate.validTo);
		if (Number.isNaN(end.getTime())) throw new Error(`end date "${certificate.validTo}" not understood`);
		return {name: /^CN=(.*)$/m.exec(certificate.subject)?.[1] ?? certificate.subject, end, endText: certificate.validTo};
	});
}

/** 'valid', 'ending' from WARN_DAYS before the end, 'ended' from the end on */
export function stateOf({end}, now) {
	const left = end.getTime() - now.getTime();
	if (left <= 0) return 'ended';
	return left <= WARN_DAYS * DAY ? 'ending' : 'valid';
}

/** What to say of [[what, pem], ...]: {lines, warnings, ended} */
export function datesReport(files, now) {
	const lines = [];
	const warnings = [];
	let ended = false;
	let first = null;
	for (const [what, pem] of files) {
		for (const certificate of certificatesOf(pem)) {
			const state = stateOf(certificate, now);
			if (state === 'ended') {
				ended = true;
				lines.push(`FAILED: ${what}: the certificate "${certificate.name}" ended on ${certificate.endText}.`);
			} else if (state === 'ending') {
				lines.push(`WARNING: ${what}: the certificate "${certificate.name}" ends on ${certificate.endText}.`);
				warnings.push(`${what}: "${certificate.name}" ends on ${certificate.endText}; from that date on the package job fails (tizen/tools/package-ci.sh)`);
			} else lines.push(`${what}: "${certificate.name}" ends on ${certificate.endText}`);
			if (!first || certificate.end < first.end) first = certificate;
		}
	}
	if (first && !ended) lines.push(`the first to end is "${first.name}", on ${first.endText}; a warning comes ${WARN_DAYS} days before`);
	return {lines, warnings, ended};
}

function main(args) {
	let now = new Date();
	if (args[0] === '--now') {
		now = new Date(args[1]);
		args = args.slice(2);
	}
	if (!args.length || Number.isNaN(now.getTime())) {
		console.error('[cert-dates] usage: cert-dates.mjs [--now <date>] <what it is>=<PEM file> ...');
		process.exit(2);
	}
	const files = args.map((arg) => [arg.slice(0, arg.indexOf('=')), arg.slice(arg.indexOf('=') + 1)]);
	let report;
	try {
		report = datesReport(files.map(([what, file]) => [what, readFileSync(file, 'utf8')]), now);
	} catch (error) {
		console.error(`[cert-dates] FAILED: ${error.message} (${files.map(([, file]) => file).join(', ')})`);
		process.exit(2);
	}
	for (const line of report.lines) console.log(`[cert-dates] ${line}`);
	if (process.env.GITHUB_ACTIONS) for (const warning of report.warnings) console.log(`::warning title=Tizen signing certificate::${warning}`);
	process.exit(report.ended ? 1 : 0);
}

if (process.argv[1] && import.meta.url === pathToFileURL(resolve(process.argv[1])).href) main(process.argv.slice(2));
