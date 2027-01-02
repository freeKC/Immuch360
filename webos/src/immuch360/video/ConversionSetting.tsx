// Immuch360: the choice of the About page for the videos the Immich server converts while they play (realtime.ts): by
// itself when the TV needs it, only when asked with the button of a video, or always; and where an administrator turns the function on when the server does
// not offer it. Not shown where no Immich server is signed in.
import React, {useCallback, useEffect, useState} from 'react';
import Dropdown from '@enact/sandstone/Dropdown';
import {i18nKey, t} from '../i18n';
import {CONVERSION_SETTINGS, conversionSetting, setConversionSetting, type ConversionSetting as Setting, type RealtimeOffer, type RealtimeSource} from './realtime';
import css from '../diagnostics/DiagnosticsPanel.module.less';

const NAMES: Record<Setting, string> = {
	auto: i18nKey('webos_realtime_setting_auto'),
	always: i18nKey('webos_realtime_setting_always'),
	ask: i18nKey('webos_realtime_setting_ask'),
};

export const ConversionSetting: React.FC<{source: RealtimeSource}> = ({source}) => {
	const [setting, setSetting] = useState<Setting>(conversionSetting);
	const [offer, setOffer] = useState<RealtimeOffer | null>(source.known());

	// Asked again each time the page opens: an administrator may just have turned it on
	useEffect(() => {
		let live = true;
		void source.offer(true).then((answer) => {
			if (live) setOffer(answer);
		});
		return () => {
			live = false;
		};
	}, [source]);

	const handleSelect = useCallback(({selected}: {selected: number}) => {
		const next = CONVERSION_SETTINGS[selected] ?? 'auto';
		setConversionSetting(next);
		setSetting(next);
	}, []);

	return (
		<div className={css.conversion} data-conversion-setting={setting} data-conversion-offer={offer ?? ''}>
			<div className={css.choice}>
				<span className={css.label}>{t('webos_realtime_setting')}</span>
				<Dropdown size="small" width="huge" selected={CONVERSION_SETTINGS.indexOf(setting)} onSelect={handleSelect}>
					{CONVERSION_SETTINGS.map((value) => t(NAMES[value]))}
				</Dropdown>
			</div>
			<p className={css.help}>{t('webos_realtime_setting_help')}</p>
			{offer === 'off' || offer === 'absent' ? <p className={css.help}>{t('webos_realtime_setting_missing')}</p> : null}
			<p className={css.help}>{t('webos_realtime_setting_sideways')}</p>
		</div>
	);
};
