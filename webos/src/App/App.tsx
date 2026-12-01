import ThemeDecorator from '@enact/sandstone/ThemeDecorator';
import Panels from '@enact/sandstone/Panels';
import {QueryCache, QueryClient, QueryClientProvider} from '@tanstack/react-query';
import React, {useCallback, useEffect, useMemo, useState} from 'react';

import {useAccounts} from '../hooks/useAccounts';
import {useRootBack} from '../hooks/useWebOSKeys';
import {RepositoryProvider} from '../domain/RepositoryContext';
import {APIError} from '../api/client';
import AppLayout from '../views/AppLayout';
import {AccountPanel} from '../views/AccountPanel/AccountPanel';
import {deriveInitial, pickGradient} from '../utils/accountVisual';
import {createPairingDriver} from '../pairing/createPairingDriver';
import type {PairedAccountResult} from '../pairing/types';
import type {AuthFormPayload, AuthSubmitResult} from '../components/AuthForm/AuthForm';

import './attachErrorHandler';
import '../styles/tokens.less';

import css from './App.module.less';
import {t} from '../immuch360/i18n';
import {features} from '../platform/features';

// Immuch360: a Samsung TV used without an Immich server (its own Plex only), chosen on the first screen and kept; an
// Immich account added later takes over as before. LG TVs keep the first screen as it was (their Plex is the bridge's).
const WITHOUT_SERVER_KEY = 'immuch360_without_server';
const readWithoutServer = (): boolean => {
	try {
		return features().plexDirect && localStorage.getItem(WITHOUT_SERVER_KEY) === '1';
	} catch {
		return false;
	}
};

const AppBase: React.FC = () => {
	const {
		accounts,
		activeAccountId,
		defaultAccountId,
		repository,
		isValidating,
		validationError,
		addAccount,
		addPairedAccount,
		removeAccount,
		switchTo,
		setAsDefault,
		retry,
	} = useAccounts();

	const pairingDriver = useMemo(() => createPairingDriver(), []);

	// The Back key listener from the first screen on, the loading screen of the start included: there, as on every
	// entry page, Back goes to the platform (webOS.platformBack, see useWebOSKeys)
	useRootBack();

	const [overlayOpen, setOverlayOpen] = useState(false);
	const [withoutServer, setWithoutServer] = useState(readWithoutServer);
	const chooseWithoutServer = useCallback(() => {
		try {
			localStorage.setItem(WITHOUT_SERVER_KEY, '1');
		} catch {
			// for this run only
		}
		setWithoutServer(true);
	}, []);

	const openOverlay = useCallback(() => setOverlayOpen(true), []);
	const closeOverlay = useCallback(() => setOverlayOpen(false), []);

	// Immuch360: a start that failed for want of a network starts again by itself when the network comes back
	const startFailed = accounts.length > 0 && !repository && !isValidating && !!validationError;
	useEffect(() => {
		if (!startFailed) return undefined;
		window.addEventListener('online', retry);
		return () => window.removeEventListener('online', retry);
	}, [startFailed, retry]);

	const activeAccount = accounts.find(a => a.id === activeAccountId) ?? null;

	const accountLetter = activeAccount ? deriveInitial(activeAccount) : '?';
	const accountGradient = activeAccount ? pickGradient(activeAccount.id) : '#3a3e46';

	const handleSwitch = useCallback(
		(id: string) => {
			switchTo(id);
			closeOverlay();
		},
		[switchTo, closeOverlay],
	);

	const handleAddAccount = useCallback(
		async (payload: AuthFormPayload): Promise<AuthSubmitResult> => {
			const result = await addAccount(payload);
			if (result.success) closeOverlay();
			return result;
		},
		[addAccount, closeOverlay],
	);

	const handleAddPairedAccount = useCallback(
		async (result: PairedAccountResult): Promise<AuthSubmitResult> => {
			const login = await addPairedAccount(result);
			if (login.success) closeOverlay();
			return login;
		},
		[addPairedAccount, closeOverlay],
	);

	const makeQueryClient = useCallback(
		() =>
			new QueryClient({
				queryCache: new QueryCache({
					onError: (error) => {
						if (error instanceof APIError && error.status === 401) openOverlay();
					},
				}),
			}),
		// Re-create only when activeAccountId changes (cache reset on account switch).
		// eslint-disable-next-line react-hooks/exhaustive-deps
		[activeAccountId],
	);

	const queryClient = useMemo(makeQueryClient, [makeQueryClient]);

	// Branch 1: no accounts at all → first-launch flow; Immuch360: a Samsung TV used without an Immich server gets its
	// Plex and About, the account button adding an Immich server when wanted
	if (accounts.length === 0 && withoutServer) {
		return (
			<div className={css.app}>
				<AppLayout serverless onOpenAccount={openOverlay} accountLetter="+" accountGradient="#3a3e46" />
				{overlayOpen && (
					<AccountPanel
						mode="overlay"
						accounts={accounts}
						activeAccountId={activeAccountId}
						defaultAccountId={defaultAccountId}
						onSwitch={handleSwitch}
						onSetDefault={setAsDefault}
						onRemove={removeAccount}
						onAddAccount={handleAddAccount}
						onAddPairedAccount={handleAddPairedAccount}
						pairingDriver={pairingDriver}
						onCloseOverlay={closeOverlay}
					/>
				)}
			</div>
		);
	}
	if (accounts.length === 0) {
		return (
			<div className={css.app}>
				<Panels>
					<AccountPanel
						mode="first-launch"
						accounts={accounts}
						activeAccountId={activeAccountId}
						defaultAccountId={defaultAccountId}
						onSwitch={handleSwitch}
						onSetDefault={setAsDefault}
						onRemove={removeAccount}
						onAddAccount={handleAddAccount}
						onAddPairedAccount={handleAddPairedAccount}
						pairingDriver={pairingDriver}
						onUseWithoutServer={features().plexDirect ? chooseWithoutServer : undefined}
					/>
				</Panels>
			</div>
		);
	}

	// Branch 2: accounts exist but no repository yet
	if (isValidating && !repository && !overlayOpen) {
		return (
			<div className={css.boot}>{t('webos_loading')}</div>
		);
	}

	if (!repository) {
		// 401 on boot or validation failed: force account switch/re-auth. Immuch360: the error of the start is shown
		// on the page with a Retry (it used to be a toast with nothing to do but pick another account)
		return (
			<div className={css.app}>
				<Panels>
					<AccountPanel
						mode="overlay"
						accounts={accounts}
						activeAccountId={activeAccountId}
						defaultAccountId={defaultAccountId}
						onSwitch={handleSwitch}
						onSetDefault={setAsDefault}
						onRemove={removeAccount}
						onAddAccount={handleAddAccount}
						onAddPairedAccount={handleAddPairedAccount}
						pairingDriver={pairingDriver}
						startError={validationError}
						onRetry={retry}
					/>
				</Panels>
			</div>
		);
	}

	// Branch 3: repository ready
	return (
		<QueryClientProvider client={queryClient}>
			<RepositoryProvider key={activeAccountId ?? undefined} repository={repository}>
				<div className={css.app}>
					{validationError && (
						<div className={css.toast}>{validationError}</div>
					)}
					<AppLayout
						onOpenAccount={openOverlay}
						accountLetter={accountLetter}
						accountGradient={accountGradient}
					/>
					{overlayOpen && (
						<AccountPanel
							mode="overlay"
							accounts={accounts}
							activeAccountId={activeAccountId}
							defaultAccountId={defaultAccountId}
							onSwitch={handleSwitch}
							onSetDefault={setAsDefault}
							onRemove={removeAccount}
							onAddAccount={handleAddAccount}
							onAddPairedAccount={handleAddPairedAccount}
							pairingDriver={pairingDriver}
							onCloseOverlay={closeOverlay}
						/>
					)}
				</div>
			</RepositoryProvider>
		</QueryClientProvider>
	);
};

export default ThemeDecorator(AppBase);
