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
	// Immuch360: the rail's width at this screen type (180 CSS px at 1920x1080, 120 at 1280x720)
	const [contentWidth, setContentWidth] = useState(() => contentWidthNow());

	// Back on a rail page other than Photos, once no layer of the page took it: Photos, with the focus on its rail item
	// (the page left may have held the focus). On Photos, the entry page, Back goes to the platform (useWebOSKeys).
	const goPhotos = useCallback(() => {
		setActiveView(entry);
		requestAnimationFrame(() => Spotlight.focus(`#${NAVIGATION_RAIL_ID} [data-view="${entry}"]`));
	}, [entry]);
	useRootBack(activeView === entry ? undefined : goPhotos);

	useEffect(() => {
		const handleResize = () => setContentWidth(contentWidthNow());
		window.addEventListener('resize', handleResize);
		return () => window.removeEventListener('resize', handleResize);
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
