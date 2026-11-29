// Immuch360: the frame of a Plex screen of the TV: a scrolling page with its back button and title, the notices and
// the error line with Retry, inside one Spotlight container.

import React, {useCallback} from 'react';
import Button from '@enact/sandstone/Button';
import Scroller from '@enact/sandstone/Scroller';
import {createSpotlightContainer} from '../../../utils/spotlight';
import {t} from '../../i18n';
import {plexErrorText} from '../messages';
import css from '../../sources/sources.module.less';

const Container = createSpotlightContainer({enterTo: 'last-focused'});

interface PageProps {
	spotlightId: string;
	title: string;
	subtitle?: string | null;
	onBack?: () => void;
	/** Buttons at the right of the header */
	actions?: React.ReactNode;
	children?: React.ReactNode;
}

export const Page: React.FC<PageProps> = ({spotlightId, title, subtitle, onBack, actions, children}) => (
	<Scroller direction="vertical" scrollMode="native" verticalScrollbar="hidden" className={css.scroller}>
		<Container spotlightId={spotlightId} className={css.page} data-plex-screen={spotlightId}>
			<div className={css.header}>
				{onBack && <Button icon="arrowlargeleft" size="small" backgroundOpacity="transparent" onClick={onBack} aria-label={t('back')} />}
				<div className={css.headerText}>
					<span className={css.title}>{title}</span>
					{subtitle && <span className={css.subtitle}>{subtitle}</span>}
				</div>
				{actions}
			</div>
			{children}
		</Container>
	</Scroller>
);

export const Notice: React.FC<{children: React.ReactNode}> = ({children}) => <div className={css.notice}>{children}</div>;

/** The words of a failure and a Retry; nothing when there is no error */
export const ErrorLine: React.FC<{error: unknown; onRetry?: () => void; text?: string}> = ({error, onRetry, text}) =>
	error ? (
		<div>
			<div className={css.error} data-plex-error="">
				{text ?? plexErrorText(error)}
			</div>
			{onRetry && (
				<Button onClick={onRetry} data-plex-key="retry">
					{t('retry')}
				</Button>
			)}
		</div>
	) : null;

/** A button that hands its value back on a click, so that a screen gives one stable handler to several buttons */
export const ActionButton: React.FC<{value: string; onSelect: (value: string) => void; icon?: string; disabled?: boolean; children: React.ReactNode}> = React.memo(({value, onSelect, icon, disabled, children}) => {
	const click = useCallback(() => onSelect(value), [onSelect, value]);
	return (
		<Button icon={icon} disabled={disabled} onClick={click}>
			{children}
		</Button>
	);
});

ActionButton.displayName = 'ActionButton';

export {css as pageCss};
