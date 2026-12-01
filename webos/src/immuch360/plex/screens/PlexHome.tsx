// Immuch360: the first Plex screen of the TV: the Plex servers kept on it, "Films" (the film libraries of every
// server, the Android TV app's Films entry), "Sign in with Plex" (the code typed at plex.tv/link), the server added by
// its address and token, Sign out, which forgets every Plex server and its token on the TV, and the two Plex settings
// the Android TV app has in its Settings (the TV app has no settings page): Wikipedia on the film page, and the
// server's conversion.

import React, {useCallback, useEffect, useState} from 'react';
import Button from '@enact/sandstone/Button';
import {t} from '../../i18n';
import {sourceStore} from '../../sources/store';
import {ChoiceButton, SourceTile, kindIcon} from '../../sources/SourceTile';
import {plexServers, signOutOfPlex, type PlexServerSource} from '../servers';
import {plexSettings, setPlexSetting, subscribePlexSettings, type PlexSettings} from '../settings';
import {clearWikipediaCache} from '../wikipedia';
import {forgetLoaded, useScreenFocus} from '../ui';
import type {PlexNavigation} from '../PlexPanel';
import {Notice, Page, pageCss as css} from './Page';

export const HOME_ID = 'plex-home';

function useServers(): PlexServerSource[] {
	const [servers, setServers] = useState(() => plexServers());
	useEffect(() => sourceStore().subscribe(() => setServers(plexServers())), []);
	return servers;
}

function useSettings(): PlexSettings {
	const [settings, setSettings] = useState(() => plexSettings());
	useEffect(() => subscribePlexSettings(() => setSettings(plexSettings())), []);
	return settings;
}

export const PlexHome: React.FC<{nav: PlexNavigation; focusKey: string | null}> = ({nav, focusKey}) => {
	const servers = useServers();
	const settings = useSettings();
	const [confirm, setConfirm] = useState(false);
	const [signedOut, setSignedOut] = useState(false);
	// Opened from the rail the focus stays on the rail, as for the other pages; back from a screen it comes here
	useScreenFocus(HOME_ID, !!focusKey, focusKey);

	const open = useCallback((id: string) => nav.push({kind: 'server', sourceId: id}), [nav]);
	const add = useCallback((what: string) => nav.push(what === 'address' ? {kind: 'address'} : {kind: 'signin'}), [nav]);
	const films = useCallback(() => {
		forgetLoaded('films:');
		nav.push({kind: 'films'});
	}, [nav]);
	const toggleSetting = useCallback((name: string) => {
		const key = name as keyof PlexSettings;
		const next = !plexSettings()[key];
		setPlexSetting(key, next);
		// Off: the leads kept on the TV are deleted, as the Flutter app does
		if (key === 'wikipedia' && !next) clearWikipediaCache();
	}, []);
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
				{servers.length > 0 && (
					<div data-plex-key="films">
						<SourceTile icon="movies" title={t('plex_films_button')} secondary={t('plex_films_choose_library')} value="films" onSelect={films} />
					</div>
				)}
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
			<div className={css.section}>{t('settings')}</div>
			<div className={css.row}>
				<span data-plex-key="setting-wikipedia">
					<ChoiceButton value="wikipedia" selected={settings.wikipedia} onSelect={toggleSetting}>
						{t('plex_film_wikipedia_setting_title')}
					</ChoiceButton>
				</span>
			</div>
			<Notice>{t('plex_film_wikipedia_setting_subtitle')}</Notice>
			<div className={css.row}>
				<span data-plex-key="setting-conversion">
					<ChoiceButton value="conversion" selected={settings.conversion} onSelect={toggleSetting}>
						{t('film_player_conversion_setting_title')}
					</ChoiceButton>
				</span>
			</div>
			<Notice>{t('webos_plex_conversion_setting_subtitle')}</Notice>
			<div className={css.notice}>{t('webos_plex_trademark')}</div>
		</Page>
	);
};
