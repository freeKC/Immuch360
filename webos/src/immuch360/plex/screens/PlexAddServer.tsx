// Immuch360: a Plex server added by its address and its token, or one already on the TV edited, typed with the TV's
// keyboard (the Flutter app's plex_server_edit page, rows A1 to A24 of the parity table): the servers found on the home
// network (discovery.ts) fill the address; the address is a plex.direct one, the whole "View XML" address (its token
// comes with it), or the server's IP and port with the token typed beside. A TV page cannot read a certificate: for a
// bare IP the TV asks plex.tv, with that token, which plex.direct addresses the server has (the Flutter app reads them
// from the server's certificate, row A11). Look up asks the server who it is without the token; Test asks it with the
// token (its libraries, its name, and at home its address outside home); Save keeps it only after a test that passed
// (or, editing, when neither the address nor the token changed). The name, the library it opens on, and its address
// outside home (a public IPv4 and its port: a name cannot be resolved by a page, row A21) are kept with it. Back or
// Cancel with changes asks whether to drop them.

import React, {useCallback, useEffect, useMemo, useRef, useState} from 'react';
import Button from '@enact/sandstone/Button';
import {FieldRow} from '../../../components/FieldRow/FieldRow';
import {useWebOSKeys} from '../../../hooks/useWebOSKeys';
import {currentLocaleTag, t} from '../../i18n';
import {newSourceId, sourceStore} from '../../sources/store';
import {ChoiceButton, SourceTile} from '../../sources/SourceTile';
import {PlexError, PlexServerClient, joinUrl, parseJson, requestText} from '../client';
import {
	connectServer,
	isPrivateIpv4,
	outsideAddressProblem,
	parseAddress,
	parseDirectHost,
	parseIdentity,
	parsePort,
	parseToken,
	splitUrl,
	typedUri,
	usableConnections,
	type LearnedAddress,
	type PlexConnection,
} from '../connect';
import {IDENTITY_HEADERS, scanAddresses, scanTargets, type FoundServer} from '../discovery';
import {plexErrorText} from '../messages';
import {PlexTv} from '../plextv';
import {container, parseSections, type PlexSection} from '../parse';
import {hashOf, learnOutsideAddress, plexFetch, plexIdentity, plexServers, type PlexServerSource} from '../servers';
import {focusPlexKey, usePlexContext, useScreenFocus} from '../ui';
import type {PlexNavigation} from '../PlexPanel';
import {Notice, Page, pageCss as css} from './Page';

export const ADD_SERVER_ID = 'plex-add-server';

/** Why a typed address or token cannot be used, null when it can */
export function addressProblem(addressText: string, tokenText: string, now: number = Date.now()): string | null {
	const address = parseAddress(addressText);
	if (address === 'empty' || address === 'invalid') return t('plex_server_address_invalid');
	if (address === 'ipv6') return t('plex_server_ipv6');
	const token = parseToken(tokenText) ?? address.token;
	if (!token) return t('webos_plex_token_needed');
	if (token.expires !== null && token.expires <= now) return t('webos_plex_token_expired');
	return null;
}

/** The line under the token field: not a token, expired, or the day a token ends; null for nothing to say */
export function tokenLine(tokenText: string, now: number = Date.now()): string | null {
	if (!tokenText.trim()) return null;
	const token = parseToken(tokenText);
	if (!token || token.kind === 'unknown') return t('plex_token_not_token');
	if (token.expires === null) return null;
	if (token.expires <= now) return t('webos_plex_token_expired');
	let date: string;
	try {
		date = new Date(token.expires).toLocaleDateString(currentLocaleTag());
	} catch {
		date = new Date(token.expires).toDateString();
	}
	return t('webos_plex_token_expires', {date});
}

/** The connections of a typed server: its https address, or for a bare IP the plex.direct ones plex.tv knows of it */
async function typedConnections(addressText: string, token: string, machineHint: string | null): Promise<{connections: PlexConnection[]; name: string | null; machineId: string | null}> {
	const address = parseAddress(addressText);
	if (typeof address === 'string') throw new PlexError('no_connection');
	const uri = typedUri(address);
	if (uri) return {connections: [{uri, local: true, relay: false}], name: null, machineId: null};
	const servers = await new PlexTv(plexFetch(), plexIdentity()).servers(token);
	for (const server of servers) {
		const usable = usableConnections(server.connections);
		const matching = usable.filter((c) => {
			const host = splitUrl(c.uri)?.host ?? '';
			return host === address.host || parseDirectHost(host)?.address === address.host;
		});
		// A server found on the network is known by its machine id even when plex.tv lists other addresses for it
		if (matching.length || (machineHint && server.machineId === machineHint && usable.length)) {
			return {connections: matching.concat(usable.filter((c) => matching.indexOf(c) < 0)), name: server.name, machineId: server.machineId};
		}
	}
	throw new PlexError('no_connection');
}

/** Who answers at a typed address, without the token: a plex.direct one over https, a bare IP at home over http */
export async function lookUp(addressText: string): Promise<{machineId: string; version: string | null}> {
	const address = parseAddress(addressText);
	if (typeof address === 'string') throw new PlexError('no_connection');
	const uri = typedUri(address) ?? (isPrivateIpv4(address.host) ? `http://${address.host}:${address.port ?? 32400}` : null);
	if (!uri) throw new PlexError('no_connection');
	// No token goes with it, so plain http at home tells no secret (the Flutter app reads the certificate there)
	const {text} = await requestText(plexFetch(), joinUrl(uri, '/identity'), IDENTITY_HEADERS, {timeoutMs: 8000});
	const identity = parseIdentity(parseJson(text));
	return {machineId: identity.machineId, version: identity.version};
}

/** What a test of the address and the token found */
interface Check {
	connections: PlexConnection[];
	uri: string;
	machineId: string;
	version: string | null;
	name: string;
	sections: PlexSection[];
	learned: LearnedAddress | null;
	local: boolean;
	address: string;
	token: string;
}

async function testServer(addressText: string, tokenText: string, machineHint: string | null, current: PlexServerSource | null): Promise<Check> {
	const parsed = parseAddress(addressText);
	const token = (parseToken(tokenText) ?? (typeof parsed === 'string' ? null : parsed.token))!.token;
	const identity = plexIdentity();
	// Editing a server whose address was left as it is: its own connections (those of plex.tv) stay
	const found = current && addressText.trim() === addressOf(current) ? {connections: current.connections ?? [], name: current.name, machineId: current.machineId ?? null} : await typedConnections(addressText, token, machineHint);
	const connected = await connectServer(found.connections, {fetch: plexFetch(), identity, machineId: found.machineId, token});
	const client = new PlexServerClient({base: connected.connection.uri, token}, plexFetch(), identity);
	const sections = parseSections(await client.json('/library/sections'));
	let name = found.name;
	if (!name) {
		const root = container(await client.json('/').catch(() => null));
		name = root && typeof root.friendlyName === 'string' ? root.friendlyName : 'Plex';
	}
	const hash = parseDirectHost(splitUrl(connected.connection.uri)?.host)?.hash ?? (current ? hashOf(current) : null);
	const learned = connected.connection.local ? await learnOutsideAddress(client, hash) : null;
	return {connections: found.connections, uri: connected.connection.uri, machineId: connected.identity.machineId, version: connected.identity.version, name, sections, learned, local: connected.connection.local, address: addressText.trim(), token};
}

/** The address field of a server kept on the TV: its remembered connection */
const addressOf = (source: PlexServerSource): string => source.uri ?? source.connections?.[0]?.uri ?? '';

export const PlexAddServer: React.FC<{nav: PlexNavigation; sourceId?: string}> = ({nav, sourceId}) => {
	const {reopen} = usePlexContext();
	const editing = useMemo(() => (sourceId ? (plexServers().find((s) => s.id === sourceId) ?? null) : null), [sourceId]);
	const initial = useMemo(
		() => ({
			address: editing ? addressOf(editing) : '',
			token: editing?.token ?? '',
			name: editing?.name ?? '',
			start: editing?.startSection ?? '',
			outsideHost: editing?.outside?.host ?? '',
			outsidePort: editing?.outside ? String(editing.outside.port) : '',
		}),
		[editing]
	);
	const [address, setAddress] = useState(initial.address);
	const [token, setToken] = useState(initial.token);
	const [showToken, setShowToken] = useState(false);
	const [name, setName] = useState(initial.name);
	const [start, setStart] = useState(initial.start);
	const [outsideHost, setOutsideHost] = useState(initial.outsideHost);
	const [outsidePort, setOutsidePort] = useState(initial.outsidePort);
	const [status, setStatus] = useState<{text: string; error: boolean; refused?: boolean} | null>(null);
	const [busy, setBusy] = useState(false);
	const [check, setCheck] = useState<Check | null>(null);
	const [card, setCard] = useState<{machineId: string; version: string | null; name: string} | null>(null);
	const [machineHint, setMachineHint] = useState<string | null>(null);
	const [askDiscard, setAskDiscard] = useState(false);
	// asked: false when the TV knows no home network to ask (no address of its own, no Immich server at home); the field
	// is then left out rather than saying that no server was found
	const [scan, setScan] = useState<{running: boolean; asked: boolean; found: FoundServer[]; attempt: number}>({running: !editing, asked: !editing, found: [], attempt: 0});
	const alive = useRef(true);
	useEffect(
		() => () => {
			alive.current = false;
		},
		[]
	);
	useScreenFocus(ADD_SERVER_ID, true, null);

	// The servers of the home network, asked without a token (GDM's place on a TV page)
	useEffect(() => {
		if (editing) return undefined;
		const controller = typeof AbortController === 'undefined' ? null : new AbortController();
		const targets = scanTargets();
		if (!targets.length) {
			setScan((s) => ({...s, running: false, asked: false}));
			return undefined;
		}
		setScan((s) => ({...s, running: true, asked: true, found: []}));
		void scanAddresses(targets, {fetch: plexFetch(), identity: plexIdentity(), signal: controller?.signal}).then((found) => {
			if (alive.current) setScan((s) => ({...s, running: false, found}));
		});
		return () => controller?.abort();
	}, [editing, scan.attempt]);
	const scanAgain = useCallback(() => setScan((s) => ({...s, attempt: s.attempt + 1})), []);
	const pickFound = useCallback(
		(value: string) => {
			const server = scan.found.find((f) => `${f.address}:${f.port}` === value);
			if (!server) return;
			setAddress(`${server.address}:${server.port}`);
			setMachineHint(server.machineId);
			setCard({machineId: server.machineId, version: server.version, name: server.address});
			setCheck(null);
			setStatus(null);
			requestAnimationFrame(() => focusPlexKey('token'));
		},
		[scan.found]
	);

	// A changed address or token needs a new test before Save
	const setAddressTyped = useCallback((value: string) => {
		setAddress(value);
		setCheck(null);
		setCard(null);
		setMachineHint(null);
	}, []);
	const setTokenTyped = useCallback((value: string) => {
		setToken(value);
		setCheck(null);
	}, []);

	const dirty = address !== initial.address || token !== initial.token || name !== initial.name || start !== initial.start || outsideHost !== initial.outsideHost || outsidePort !== initial.outsidePort;
	const accessUnchanged = !!editing && address.trim() === initial.address && token === initial.token;
	const outsideProblem = outsideAddressProblem(outsideHost, outsidePort);

	const runLookUp = useCallback(async () => {
		setBusy(true);
		setStatus({text: t('plex_signin_connecting'), error: false});
		try {
			const found = await lookUp(address);
			if (!alive.current) return;
			setCard({machineId: found.machineId, version: found.version, name: name || address.trim()});
			setMachineHint(found.machineId);
			setStatus(null);
		} catch (error) {
			if (alive.current) setStatus({text: plexErrorText(error), error: true});
		} finally {
			if (alive.current) setBusy(false);
		}
	}, [address, name]);

	const runTest = useCallback(async (): Promise<Check | null> => {
		const problem = addressProblem(address, token);
		if (problem) {
			setStatus({text: problem, error: true});
			return null;
		}
		setBusy(true);
		setStatus({text: t('plex_signin_connecting'), error: false});
		try {
			const found = await testServer(address, token, machineHint, editing);
			if (!alive.current) return null;
			setCheck(found);
			setCard({machineId: found.machineId, version: found.version, name: found.name});
			if (!name) setName(found.name);
			setStatus({text: t('plex_connected', {count: found.sections.length}), error: false});
			return found;
		} catch (error) {
			if (alive.current) setStatus({text: plexErrorText(error), error: true, refused: error instanceof PlexError && error.code === 'refused'});
			return null;
		} finally {
			if (alive.current) setBusy(false);
		}
	}, [address, token, machineHint, editing, name]);

	const save = useCallback(async () => {
		if (outsideProblem) return;
		let tested = check;
		if (!tested && !accessUnchanged) tested = await runTest();
		if (!tested && !accessUnchanged) return;
		const port = parsePort(outsidePort.trim()) ?? 32400;
		const outside = outsideHost.trim() ? {host: outsideHost.trim(), port} : null;
		const url = tested ? splitUrl(tested.uri) : null;
		const direct = parseDirectHost(url?.host);
		const kept = tested ? plexServers().find((s) => s.machineId === tested!.machineId) : editing;
		const base: PlexServerSource = editing ?? ({id: kept?.id ?? newSourceId(), kind: 'plex', name: '', connections: []} as PlexServerSource);
		const source: PlexServerSource = tested
			? {
					...base,
					id: editing?.id ?? kept?.id ?? base.id,
					kind: 'plex',
					name: name.trim() || tested.name,
					address: direct?.address ?? url?.host ?? '',
					port: url?.port ?? 32400,
					hash: direct?.hash ?? (editing ? hashOf(editing) : null),
					token: tested.token,
					machineId: tested.machineId,
					connections: tested.connections,
					uri: tested.uri,
					learned: tested.learned ?? editing?.learned ?? null,
					outside,
					startSection: start || null,
				}
			: {...base, name: name.trim() || base.name, outside, startSection: start || null};
		sourceStore().save(source);
		// The server is opened again with what was saved (its token, its addresses)
		reopen(source.id);
		if (editing) nav.back();
		else nav.replace({kind: 'server', sourceId: source.id});
	}, [check, accessUnchanged, runTest, outsideHost, outsidePort, outsideProblem, editing, name, start, nav, reopen]);

	const cancel = useCallback(() => {
		if (dirty && !askDiscard) setAskDiscard(true);
		else nav.back();
	}, [dirty, askDiscard, nav]);
	const keep = useCallback(() => setAskDiscard(false), []);
	useWebOSKeys({onBack: askDiscard ? keep : dirty ? cancel : undefined});
	useEffect(() => {
		if (!askDiscard) return undefined;
		const raf = requestAnimationFrame(() => focusPlexKey('discard-keep'));
		return () => cancelAnimationFrame(raf);
	}, [askDiscard]);

	const toggleToken = useCallback(() => setShowToken((on) => !on), []);
	const typeNewToken = useCallback(() => {
		setTokenTyped('');
		setStatus(null);
		requestAnimationFrame(() => focusPlexKey('token'));
	}, [setTokenTyped]);
	const pickStart = useCallback((value: string) => setStart(value), []);

	const sections = check?.sections ?? null;
	const learned = check?.learned ?? editing?.learned ?? null;
	const line = tokenLine(token);
	return (
		<Page spotlightId={ADD_SERVER_ID} title={editing ? t('plex_server_edit') : t('plex_server_add')} onBack={cancel}>
			{askDiscard && (
				<div>
					<div className={css.section}>{t('form_discard_changes_title')}</div>
					<Notice>{t('form_discard_changes_body')}</Notice>
					<div className={css.row}>
						<span data-plex-key="discard-keep">
							<Button onClick={keep}>{t('form_discard_changes_keep')}</Button>
						</span>
						<Button onClick={nav.back} data-plex-key="discard">
							{t('form_discard_changes_discard')}
						</Button>
					</div>
				</div>
			)}
			<div className={css.form}>
				{!editing && scan.asked && (
					<div className={css.field} data-plex-scan="">
						<span className={css.label}>{t('network_share_scan_title')}</span>
						{scan.running && <Notice>{t('plex_scan_scanning')}</Notice>}
						{!scan.running && scan.found.length === 0 && <Notice>{t('plex_scan_none_found')}</Notice>}
						{scan.found.length > 0 && (
							<div className={css.grid}>
								{scan.found.map((f) => (
									<div key={f.machineId} data-plex-key={`found:${f.address}`}>
										<SourceTile icon="movies" title={t('network_share_scan_type_plex')} secondary={t('plex_server_found', {name: `${f.address}:${f.port}`, version: f.version ?? '?', id: f.machineId.slice(0, 8)})} value={`${f.address}:${f.port}`} onSelect={pickFound} />
									</div>
								))}
							</div>
						)}
						{!scan.running && (
							<div className={css.row}>
								<Button size="small" icon="refresh" onClick={scanAgain} data-plex-key="scan-again">
									{t('network_share_scan_again')}
								</Button>
							</div>
						)}
					</div>
				)}
				<div className={css.field}>
					<span className={css.label}>{t('plex_server_address')}</span>
					<div className={css.row}>
						<FieldRow value={address} onChange={setAddressTyped} placeholder="https://1-2-3-4.….plex.direct:32400" />
						<Button size="small" disabled={busy || !address.trim()} onClick={runLookUp} data-plex-key="look-up">
							{t('plex_server_look_up')}
						</Button>
					</div>
					<Notice>{t('plex_server_address_hint')}</Notice>
					{card && (
						<div className={css.notice} data-plex-card="">
							{t('plex_server_found', {name: card.name, version: card.version ?? '?', id: card.machineId})}
						</div>
					)}
				</div>
				<div className={css.field}>
					<span className={css.label}>{t('plex_token')}</span>
					<div className={css.row}>
						<span data-plex-key="token">
							<FieldRow value={token} onChange={setTokenTyped} type={showToken ? 'text' : 'password'} />
						</span>
						<Button size="small" onClick={toggleToken} data-plex-key="token-show">
							{showToken ? t('hide_password') : t('show_password')}
						</Button>
					</div>
					{line && <div className={css.notice} data-plex-token-line="">{line}</div>}
					<Notice>{t('plex_token_rights')}</Notice>
					<div className={css.label}>{t('plex_token_how')}</div>
					<Notice>{t('webos_plex_token_guide')}</Notice>
					<Notice>{t('plex_token_guide_admin')}</Notice>
				</div>
				<div className={`${css.row} ${css.buttons}`}>
					<Button disabled={busy} onClick={runTest} data-plex-key="connect">
						{t('webos_connect')}
					</Button>
				</div>
				{status && (
					<div className={status.error ? css.error : css.notice} data-plex-error={status.error ? '' : undefined} data-plex-status="">
						{status.text}
					</div>
				)}
				{status?.refused && (
					<Button size="small" onClick={typeNewToken} data-plex-key="type-new-token">
						{t('webos_plex_token_type_new')}
					</Button>
				)}
				<div className={css.field}>
					<span className={css.label}>{t('network_share_name')}</span>
					<span data-plex-key="name">
						<FieldRow value={name} onChange={setName} placeholder={check?.name ?? editing?.name ?? 'Plex'} />
					</span>
				</div>
				{(sections || start) && (
					<div className={css.field}>
						<span className={css.label}>{t('network_share_root_path')}</span>
						<div className={css.row}>
							<ChoiceButton value="" selected={!start} onSelect={pickStart}>
								{t('webos_plex_start_whole')}
							</ChoiceButton>
							{(sections ?? []).map((s) => (
								<ChoiceButton key={s.key} value={s.key} selected={start === s.key} onSelect={pickStart}>
									{s.title}
								</ChoiceButton>
							))}
						</div>
					</div>
				)}
				<div className={css.field} data-plex-outside="">
					<span className={css.label}>{t('plex_remote_title')}</span>
					{(check || editing) && <Notice>{learned ? t('plex_remote_learned', {address: learned.host, port: String(learned.port)}) : t('plex_remote_unknown')}</Notice>}
					<span className={css.label}>{t('plex_remote_address')}</span>
					<span data-plex-key="outside-address">
						<FieldRow value={outsideHost} onChange={setOutsideHost} placeholder="203.0.113.7" />
					</span>
					<span className={css.label}>{t('plex_remote_port')}</span>
					<span data-plex-key="outside-port">
						<FieldRow value={outsidePort} onChange={setOutsidePort} placeholder={learned ? String(learned.port) : '32400'} />
					</span>
					{outsideProblem && (
						<div className={css.error} data-plex-error="">
							{outsideProblem === 'name' ? t('webos_plex_remote_ip_only') : t('plex_server_address_invalid')}
						</div>
					)}
				</div>
				<div className={`${css.row} ${css.buttons}`}>
					<Button disabled={busy || !!outsideProblem} onClick={save} data-plex-key="save">
						{t('save')}
					</Button>
					<Button onClick={cancel}>{t('cancel')}</Button>
				</div>
			</div>
		</Page>
	);
};
