// Immuch360: the first Plex screen of the TV: the Plex servers kept on it, "Sign in with Plex" (the code typed at
// plex.tv/link), the server added by its address and token, and Sign out, which forgets every Plex server and its
// token on the TV.

import React, {useCallback, useEffect, useState} from 'react';
import Button from '@enact/sandstone/Button';
import {t} from '../../i18n';
import {sourceStore} from '../../sources/store';
import {SourceTile, kindIcon} from '../../sources/SourceTile';
import {plexServers, signOutOfPlex, type PlexServerSource} from '../servers';
import {forgetLoaded, useScreenFocus} from '../ui';
import type {PlexNavigation} from '../PlexPanel';
import {Notice, Page, pageCss as css} from './Page';

export const HOME_ID = 'plex-home';

function useServers(): PlexServerSource[] {
	const [servers, setServers] = useState(() => plexServers());
	useEffect(() => sourceStore().subscribe(() => setServers(plexServers())), []);
	return servers;
}

export const PlexHome: React.FC<{nav: PlexNavigation; focusKey: string | null}> = ({nav, focusKey}) => {
	const servers = useServers();
	const [confirm, setConfirm] = useState(false);
	const [signedOut, setSignedOut] = useState(false);
	// Opened from the rail the focus stays on the rail, as for the other pages; back from a screen it comes here
	useScreenFocus(HOME_ID, !!focusKey, focusKey);

	const open = useCallback((id: string) => nav.push({kind: 'server', sourceId: id}), [nav]);
	const add = useCallback((what: string) => nav.push(what === 'address' ? {kind: 'address'} : {kind: 'signin'}), [nav]);
	const toggle = useCallback(() => setConfirm((on) => !on), []);
	const signOut = useCallback(() => {
		signOutOfPlex();
		forgetLoaded();
		setConfirm(false);
		setSignedOut(true);
	}, []);

	return (
		<Page
			spotlightId={HOME_ID}
			title={t('network_share_scan_type_plex')}
			subtitle={t('webos_plex_home_subtitle')}
			actions={
				servers.length > 0 ? (
					<Button size="small" icon="logout" onClick={toggle} data-plex-key="sign-out">
						{t('webos_plex_sign_out')}
					</Button>
				) : null
			}
		>
			{confirm && (
				<div>
					<Notice>{t('webos_plex_sign_out_confirm', {count: servers.length})}</Notice>
					<Notice>{t('plex_remove_note_plex_tv')}</Notice>
					<div className={css.row}>
						<Button onClick={signOut} data-plex-key="sign-out-confirm">
							{t('webos_plex_sign_out')}
						</Button>
						<Button onClick={toggle}>{t('cancel')}</Button>
					</div>
				</div>
			)}
			{signedOut && servers.length === 0 && <Notice>{t('webos_plex_signed_out')}</Notice>}
			{servers.length === 0 && !signedOut && <Notice>{t('plex_signin_privacy')}</Notice>}
			<div className={css.grid}>
				{servers.map((server) => (
					<div key={server.id} data-plex-key={`server:${server.id}`}>
						<SourceTile icon={kindIcon('plex')} title={server.name} secondary={server.owned === false ? t('plex_signin_shared') : t('network_share_type_plex')} value={server.id} onSelect={open} />
					</div>
				))}
				<div data-plex-key="signin">
					<SourceTile icon="plus" title={t('plex_signin_start')} secondary="plex.tv/link" value="signin" onSelect={add} />
				</div>
				<div data-plex-key="address">
					<SourceTile icon="plus" title={t('plex_server_add')} secondary={t('webos_plex_by_address')} value="address" onSelect={add} />
				</div>
			</div>
			<div className={css.notice}>{t('webos_plex_trademark')}</div>
		</Page>
	);
};
