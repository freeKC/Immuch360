import React, {useCallback, useMemo} from 'react';
import Icon from '@enact/sandstone/Icon';
import {createSpotlightContainer, SpottableButton} from '../../utils/spotlight';
import {NAVIGATION_RAIL_ID} from '../../utils/constants';
import type {View} from '../../types/navigation';
import css from './NavigationRail.module.less';
import {i18nKey, t} from '../../immuch360/i18n';
import {features} from '../../platform/features';

interface NavigationRailProps {
	activeView: View;
	onNavigate: (view: View) => void;
	onOpenAccount: () => void;
	accountLetter: string;
	accountGradient: string;
	/** Immuch360: the pages a Samsung TV used without an Immich server has (Network shares for Plex, About) */
	views?: View[];
	/** Immuch360: called once the rail is in the page and laid out, its width set by its labels (AppLayout reads it) */
	onLaidOut?: () => void;
}

// Immuch360: labels from the fork's i18n/ files
const NAV_ITEMS: {view: View; icon: string; label: string}[] = [
	{view: 'photos', icon: 'picture', label: i18nKey('photos')},
	{view: 'albums', icon: 'folder', label: i18nKey('albums')},
	{view: 'places', icon: 'location', label: i18nKey('places')},
	{view: 'search', icon: 'search', label: i18nKey('search')},
	{view: 'sources', icon: 'network', label: i18nKey('network_shares')},
	{view: 'about', icon: 'info', label: i18nKey('about')},
];

const RailContainer = createSpotlightContainer({enterTo: 'last-focused'});

// Immuch360: a label is never cut ("Network shares", and longer ones in other languages): it goes on two lines, and the
// rail widens to its longest word (NavigationRail.module.less), so no ellipsis nor rolling text is needed
const RailItem = SpottableButton;

// Immuch360: "Network shares" holds the media bridge's sources on webOS, the app's own Plex on a Samsung TV (the media
// bridge runs in the webOS service, which a Samsung TV has not)
const navItems = () => {
	const {sources, plexDirect} = features();
	return sources || plexDirect ? NAV_ITEMS : NAV_ITEMS.filter(({view}) => view !== 'sources');
};

export const NavigationRail: React.FC<NavigationRailProps> = React.memo(({activeView, onNavigate, onOpenAccount, accountLetter, accountGradient, views, onLaidOut}) => {
	const items = useMemo(() => navItems().filter(({view}) => !views || views.indexOf(view) >= 0), [views]);
	// A ref of an element of the rail (the container's own ref is its component): called in the commit that put it in
	// the page, before it is painted
	const laidOut = useCallback(
		(node: HTMLDivElement | null) => {
			if (node && onLaidOut) onLaidOut();
		},
		[onLaidOut]
	);
	const navHandlers = useMemo(
		() => Object.fromEntries(items.map(({view}) => [view, () => onNavigate(view)])),
		[items, onNavigate]
	);

	return (
		// Keep the DOM destination stable, but let Spotlight allocate an ID per mount. During
		// an account switch Enact registers the new rail in render before removing the old one;
		// sharing a Spotlight ID lets the old rail's cleanup unregister the replacement.
		<RailContainer className={css.rail} id={NAVIGATION_RAIL_ID}>
			{items.map(({view, icon, label}) => (
				<RailItem
					key={view}
					data-view={view}
					aria-current={activeView === view ? 'page' : undefined}
					className={[css.navItem, activeView === view ? css.active : ''].filter(Boolean).join(' ')}
					onClick={navHandlers[view]}
				>
					<div className={css.iconContainer}>
						<Icon size="tiny">{icon}</Icon>
					</div>
					<div className={css.label} data-rail-label>
						{t(label)}
					</div>
				</RailItem>
			))}
			<div className={css.spacer} ref={laidOut} />
			<div className={css.divider} />
			<RailItem className={css.navItem} onClick={onOpenAccount}>
				<div className={css.iconContainer}>
					<span className={css.avatar} style={{background: accountGradient}}>
						{accountLetter}
					</span>
				</div>
				<div className={css.label} data-rail-label>
					{t('account')}
				</div>
			</RailItem>
		</RailContainer>
	);
});

NavigationRail.displayName = 'NavigationRail';
