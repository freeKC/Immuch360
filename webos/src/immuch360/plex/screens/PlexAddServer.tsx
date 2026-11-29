// Immuch360: a Plex server added by its address and its token, typed with the TV's keyboard (the way of the Flutter
// app's plex_server_edit page): a plex.direct address, the whole "View XML" address (its token comes with it), or the
// server's IP and port with the token typed beside. A TV page cannot read a certificate: for a bare IP the TV asks
// plex.tv, with that token, which plex.direct addresses the server has (the Flutter app reads them from the server's
// certificate instead, study of 29 November 2026, row A11). The server is saved only once the token was tested on it.

import React, {useCallback, useEffect, useRef, useState} from 'react';
import Button from '@enact/sandstone/Button';
import {FieldRow} from '../../../components/FieldRow/FieldRow';
import {t} from '../../i18n';
import {newSourceId, sourceStore} from '../../sources/store';
import {PlexError, PlexServerClient} from '../client';
import {connectServer, parseAddress, parseDirectHost, parseToken, splitUrl, typedUri, usableConnections, type PlexConnection} from '../connect';
import {plexErrorText} from '../messages';
import {PlexTv} from '../plextv';
import {container, parseSections} from '../parse';
import {plexFetch, plexIdentity, plexServers, type PlexServerSource} from '../servers';
import {forgetLoaded, useScreenFocus} from '../ui';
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

/** The connections of a typed server: its https address, or for a bare IP the plex.direct ones plex.tv knows of it */
async function typedConnections(addressText: string, token: string, signal?: AbortSignal): Promise<{connections: PlexConnection[]; name: string | null; machineId: string | null}> {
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
		if (matching.length) return {connections: matching.concat(usable.filter((c) => matching.indexOf(c) < 0)), name: server.name, machineId: server.machineId};
	}
	if (signal?.aborted) throw new PlexError('cancelled');
	throw new PlexError('no_connection');
}

export const PlexAddServer: React.FC<{nav: PlexNavigation}> = ({nav}) => {
	const [address, setAddress] = useState('');
	const [token, setToken] = useState('');
	const [status, setStatus] = useState<{text: string; error: boolean} | null>(null);
	const [busy, setBusy] = useState(false);
	const alive = useRef(true);
	useEffect(
		() => () => {
			alive.current = false;
		},
		[]
	);
	useScreenFocus(ADD_SERVER_ID, true, null);

	const connect = useCallback(async () => {
		const problem = addressProblem(address, token);
		if (problem) {
			setStatus({text: problem, error: true});
			return;
		}
		const parsed = parseAddress(address);
		const typed = (parseToken(token) ?? (typeof parsed === 'string' ? null : parsed.token))!.token;
		setBusy(true);
		setStatus({text: t('plex_signin_connecting'), error: false});
		try {
			const found = await typedConnections(address, typed);
			const identity = plexIdentity();
			const connected = await connectServer(found.connections, {fetch: plexFetch(), identity, machineId: found.machineId, token: typed});
			const client = new PlexServerClient({base: connected.connection.uri, token: typed}, plexFetch(), identity);
			const sections = parseSections(await client.json('/library/sections'));
			let name = found.name;
			if (!name) {
				const root = container(await client.json('/').catch(() => null));
				name = root && typeof root.friendlyName === 'string' ? root.friendlyName : 'Plex';
			}
			if (!alive.current) return;
			const url = splitUrl(connected.connection.uri);
			const direct = parseDirectHost(url?.host);
			const kept = plexServers().find((s) => s.machineId === connected.identity.machineId);
			const source: PlexServerSource = {
				id: kept?.id ?? newSourceId(),
				kind: 'plex',
				name: name!,
				address: direct?.address ?? url?.host ?? '',
				port: url?.port ?? 32400,
				hash: direct?.hash ?? null,
				token: typed,
				machineId: connected.identity.machineId,
				connections: found.connections,
				uri: connected.connection.uri,
			};
			sourceStore().save(source);
			forgetLoaded(`server:${source.id}`);
			setStatus({text: t('plex_connected', {count: sections.length}), error: false});
			nav.replace({kind: 'server', sourceId: source.id});
		} catch (error) {
			if (alive.current) setStatus({text: plexErrorText(error), error: true});
		} finally {
			if (alive.current) setBusy(false);
		}
	}, [address, token, nav]);

	return (
		<Page spotlightId={ADD_SERVER_ID} title={t('plex_server_add')} onBack={nav.back}>
			<div className={css.form}>
				<div className={css.field}>
					<span className={css.label}>{t('plex_server_address')}</span>
					<FieldRow value={address} onChange={setAddress} placeholder="https://1-2-3-4.….plex.direct:32400" />
					<Notice>{t('plex_server_address_hint')}</Notice>
				</div>
				<div className={css.field}>
					<span className={css.label}>{t('plex_token')}</span>
					<FieldRow value={token} onChange={setToken} type="password" />
					<Notice>{t('plex_token_rights')}</Notice>
					<Notice>{t('webos_plex_token_guide')}</Notice>
				</div>
				{status && (
					<div className={status.error ? css.error : css.notice} data-plex-error={status.error ? '' : undefined}>
						{status.text}
					</div>
				)}
				<div className={`${css.row} ${css.buttons}`}>
					<Button disabled={busy} onClick={connect} data-plex-key="connect">
						{t('webos_connect')}
					</Button>
					<Button onClick={nav.back}>{t('cancel')}</Button>
				</div>
			</div>
		</Page>
	);
};
