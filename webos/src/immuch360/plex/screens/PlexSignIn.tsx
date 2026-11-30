// Immuch360: "Sign in with Plex" on the TV: the 4 character code of plex.tv shown large with a QR code of
// plex.tv/link (the QR does not hold the code), plex.tv asked every 2 s; once linked, the account's servers are read,
// the user picks one when there are several (owned ones first, "Shared with you" for the others), the TV tries its
// addresses at home first and keeps the one that answered, with the server's own token. The account token is dropped.
// An ended code offers a new one; plex.tv refusing or not answering is said in plain words.

import React, {useCallback, useEffect, useRef, useState} from 'react';
import Button from '@enact/sandstone/Button';
import Spotlight from '@enact/spotlight';
import {QrCode} from '../../../components/QrCode/QrCode';
import {t} from '../../i18n';
import {sourceStore} from '../../sources/store';
import {SourceTile, kindIcon} from '../../sources/SourceTile';
import {PlexError} from '../client';
import {connectServer, usableConnections} from '../connect';
import {plexErrorText, signInErrorText} from '../messages';
import {PLEX_LINK_URL, PlexTv, signIn, type PlexTvPin, type PlexTvServer, type SignInState} from '../plextv';
import {plexFetch, plexIdentity, plexServers, sourceOf} from '../servers';
import {forgetLoaded} from '../ui';
import type {PlexNavigation} from '../PlexPanel';
import {Notice, Page, pageCss as css} from './Page';

export const SIGN_IN_ID = 'plex-sign-in';

type Step =
	| SignInState
	| {kind: 'listing'}
	| {kind: 'choose'; servers: PlexTvServer[]; token: string}
	| {kind: 'connecting'; server: PlexTvServer}
	| {kind: 'none'}
	| {kind: 'serverFailed'; error: unknown; servers: PlexTvServer[]; token: string};

export const PlexSignIn: React.FC<{nav: PlexNavigation}> = ({nav}) => {
	const [step, setStep] = useState<Step>({kind: 'requesting'});
	const [round, setRound] = useState(0);
	const alive = useRef(true);
	useEffect(
		() => () => {
			alive.current = false;
		},
		[]
	);

	const connect = useCallback(
		async (server: PlexTvServer, servers: PlexTvServer[], token: string) => {
			setStep({kind: 'connecting', server});
			try {
				const connections = usableConnections(server.connections);
				const connected = await connectServer(connections, {fetch: plexFetch(), identity: plexIdentity(), machineId: server.machineId, token: server.accessToken ?? token});
				if (!alive.current) return;
				// The same server signed in again replaces the one kept, with its new token
				const kept = plexServers().find((s) => s.machineId === server.machineId);
				const source = sourceOf(server, connected, connections, token, kept?.id);
				sourceStore().save(source);
				forgetLoaded(`server:${source.id}`);
				nav.replace({kind: 'server', sourceId: source.id});
			} catch (error) {
				if (alive.current) setStep({kind: 'serverFailed', error, servers, token});
			}
		},
		[nav]
	);

	// The code, plex.tv asked until it was typed, then the account's servers
	useEffect(() => {
		const plexTv = new PlexTv(plexFetch(), plexIdentity());
		const stop = signIn(plexTv, (state) => {
			if (!alive.current) return;
			if (state.kind !== 'authorised') {
				setStep(state);
				return;
			}
			setStep({kind: 'listing'});
			plexTv.servers(state.token).then(
				(servers) => {
					if (!alive.current) return;
					if (!servers.length) setStep({kind: 'none'});
					else if (servers.length === 1) void connect(servers[0]!, servers, state.token);
					else setStep({kind: 'choose', servers, token: state.token});
				},
				(error) => alive.current && setStep({kind: 'failed', error: error instanceof PlexError ? error : new PlexError('unreachable')})
			);
		});
		return stop;
	}, [round, connect]);

	const again = useCallback(() => setRound((n) => n + 1), []);
	const servers = step.kind === 'choose' || step.kind === 'serverFailed' ? step.servers : null;
	const token = step.kind === 'choose' || step.kind === 'serverFailed' ? step.token : null;
	const pick = useCallback(
		(machineId: string) => {
			const server = servers?.find((s) => s.machineId === machineId);
			if (server && token) void connect(server, servers!, token);
		},
		[servers, token, connect]
	);

	// Each step takes the focus: the code's Cancel, the servers, Get a new code
	useEffect(() => {
		const raf = requestAnimationFrame(() => Spotlight.focus(SIGN_IN_ID));
		return () => cancelAnimationFrame(raf);
	}, [step.kind]);

	let body: React.ReactNode;
	switch (step.kind) {
		case 'requesting':
			body = <Notice>{t('plex_signin_requesting')}</Notice>;
			break;
		case 'waiting':
			body = <PinCode pin={step.pin} onCancel={nav.back} />;
			break;
		case 'listing':
			body = <Notice>{t('plex_signin_listing')}</Notice>;
			break;
		case 'connecting':
			body = (
				<>
					<Notice>{step.server.name}</Notice>
					<Notice>{t('plex_signin_connecting')}</Notice>
				</>
			);
			break;
		case 'none':
			body = (
				<>
					<div className={css.error}>{t('plex_signin_no_servers')}</div>
					<Button onClick={nav.back}>{t('cancel')}</Button>
				</>
			);
			break;
		case 'expired':
			body = (
				<>
					<div className={css.error} data-plex-error="">
						{t('plex_signin_expired')}
					</div>
					<Button onClick={again} data-plex-key="new-code">
						{t('plex_signin_new_code')}
					</Button>
				</>
			);
			break;
		case 'failed':
			body = (
				<>
					<div className={css.error} data-plex-error="">
						{signInErrorText(step.error)}
					</div>
					<Button onClick={again}>{t('retry')}</Button>
				</>
			);
			break;
		default: {
			const list = servers ?? [];
			body = (
				<>
					{step.kind === 'serverFailed' && (
						<div className={css.error} data-plex-error="">
							{plexErrorText(step.error)}
						</div>
					)}
					<div className={css.section}>{t('plex_signin_choose')}</div>
					<div className={css.grid}>
						{list.map((server) => (
							<div key={server.machineId} data-plex-key={`account:${server.machineId}`}>
								<SourceTile icon={kindIcon('plex')} title={server.name} secondary={server.owned ? t('network_share_type_plex') : t('plex_signin_shared')} value={server.machineId} onSelect={pick} />
							</div>
						))}
					</div>
				</>
			);
		}
	}

	return (
		<Page spotlightId={SIGN_IN_ID} title={t('plex_signin_title')} onBack={nav.back}>
			{body}
		</Page>
	);
};

const PinCode: React.FC<{pin: PlexTvPin; onCancel: () => void}> = ({pin, onCancel}) => (
	<>
		<Notice>{t('plex_signin_code_intro')}</Notice>
		<div className={css.pinBox}>
			<QrCode value={PLEX_LINK_URL} className={css.qr} />
			<div className={css.pinCode} data-plex-pin={pin.code}>
				{pin.code}
			</div>
		</div>
		<Notice>{t('plex_signin_privacy')}</Notice>
		<Button onClick={onCancel} data-plex-key="cancel">
			{t('cancel')}
		</Button>
	</>
);
