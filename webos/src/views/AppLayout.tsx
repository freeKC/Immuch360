import React, {useCallback, useEffect, useState} from 'react';
import Spotlight from '@enact/spotlight';
import {NAVIGATION_RAIL_ID} from '../utils/constants';
import {contentWidthNow} from '../utils/layout';
import {useRootBack} from '../hooks/useWebOSKeys';
import {createSpotlightContainer} from '../utils/spotlight';
import {NavigationRail} from '../components/NavigationRail/NavigationRail';
import {OfflineNotice} from '../components/OfflineNotice/OfflineNotice';
import MainPanel from './MainPanel';
import AlbumsPanel from './AlbumsPanel';
import PlacesPanel from './PlacesPanel';
import SearchPanel from './SearchPanel';
import DiagnosticsPanel from '../immuch360/diagnostics/DiagnosticsPanel';
import SourcesPanel from '../immuch360/sources/SourcesPanel';
import PlexPanel from '../immuch360/plex/PlexPanel';
import {features} from '../platform/features';
import type {View} from '../types/navigation';
import css from './AppLayout.module.less';

interface AppLayoutProps {
	onOpenAccount: () => void;
	accountLetter: string;
	accountGradient: string;
	// Immuch360: a Samsung TV used without an Immich server: its Plex (Network shares) and About only, no repository
	serverless?: boolean;
}

const SERVERLESS_VIEWS: View[] = ['sources', 'about'];

const ViewContainer = createSpotlightContainer({enterTo: 'last-focused'});

const AppLayout: React.FC<AppLayoutProps> = ({onOpenAccount, accountLetter, accountGradient, serverless = false}) => {
	const entry: View = serverless ? 'sources' : 'photos';
	const [activeView, setActiveView] = useState<View>(entry);
	// Immuch360: the width the rail leaves: the rail is at least 180 CSS px at 1920x1080 (144 at 1280x720) and wider
	// where its labels need it, read once it is laid out
	const [contentWidth, setContentWidth] = useState(() => contentWidthNow());

	// Back on a rail page other than Photos, once no layer of the page took it: Photos, with the focus on its rail item
	// (the page left may have held the focus). On Photos, the entry page, Back goes to the platform (useWebOSKeys).
	const goPhotos = useCallback(() => {
		setActiveView(entry);
		requestAnimationFrame(() => Spotlight.focus(`#${NAVIGATION_RAIL_ID} [data-view="${entry}"]`));
	}, [entry]);
	useRootBack(activeView === entry ? undefined : goPhotos);

	// Immuch360: again once the rail is laid out (its labels in the language in use), before the first paint, so that the
	// pages are laid out once at their width; and when a font comes in, which can widen it
	const railLaidOut = useCallback(() => setContentWidth(contentWidthNow()), []);

	useEffect(() => {
		const handleResize = () => setContentWidth(contentWidthNow());
		window.addEventListener('resize', handleResize);
		const fonts = (document as {fonts?: EventTarget}).fonts;
		if (fonts && typeof fonts.addEventListener === 'function') fonts.addEventListener('loadingdone', handleResize);
		return () => {
			window.removeEventListener('resize', handleResize);
			if (fonts && typeof fonts.removeEventListener === 'function') fonts.removeEventListener('loadingdone', handleResize);
		};
	}, []);

	return (
		<div className={css.layout}>
			<NavigationRail
				activeView={activeView}
				onNavigate={setActiveView}
				onOpenAccount={onOpenAccount}
				accountLetter={accountLetter}
				accountGradient={accountGradient}
				views={serverless ? SERVERLESS_VIEWS : undefined}
				onLaidOut={railLaidOut}
			/>
			{/*
				MainPanel reste mounté (CSS-hidden) pour préserver la position de scroll
				du timeline. Le cache TanStack survit déjà via QueryClientProvider en haut, donc l'unmount
				ne perdrait que la position scroll. Albums/Search réinitialisent leur navigation interne à
				chaque retour, ce qui est désiré côté UX.
			*/}
			<ViewContainer className={css.viewContainer}>
				{!serverless && (
					<div className={activeView === 'photos' ? css.panelActive : css.panelHidden}>
						<MainPanel contentWidth={contentWidth} />
					</div>
				)}
				{activeView === 'albums' && (
					<div className={css.panelActive}>
						<AlbumsPanel contentWidth={contentWidth} />
					</div>
				)}
				{activeView === 'places' && (
					<div className={css.panelActive}>
						<PlacesPanel contentWidth={contentWidth} />
					</div>
				)}
				{activeView === 'search' && (
					<div className={css.panelActive}>
						<SearchPanel contentWidth={contentWidth} />
					</div>
				)}
				{activeView === 'sources' && (
					<div className={css.panelActive}>
						{features().plexDirect ? <PlexPanel contentWidth={contentWidth} /> : <SourcesPanel contentWidth={contentWidth} />}
					</div>
				)}
				{activeView === 'about' && (
					<div className={css.panelActive}>
						<DiagnosticsPanel />
					</div>
				)}
			</ViewContainer>
			<OfflineNotice />
		</div>
	);
};

export default AppLayout;
