// Immuch360: the choice of the About page for the videos the Immich server converts, and what it says of the server
import React from 'react';
import {act, render, screen} from '@testing-library/react';
import {ConversionSetting} from './ConversionSetting';
import {conversionSetting, type RealtimeOffer, type RealtimeSource} from './realtime';

const mockDropdown: {onSelect: ((ev: {selected: number}) => void) | null; selected: number} = {onSelect: null, selected: -1};
jest.mock('@enact/sandstone/Dropdown', () => ({
	__esModule: true,
	default: ({children, selected, onSelect}: {children: string[]; selected: number; onSelect: (ev: {selected: number}) => void}) => {
		mockDropdown.onSelect = onSelect;
		mockDropdown.selected = selected;
		return <ul>{children.map((text) => <li key={text}>{text}</li>)}</ul>;
	},
}));

const show = async (offer: RealtimeOffer) => {
	const ask = jest.fn(() => Promise.resolve(offer));
	render(<ConversionSetting source={{known: () => null, offer: ask} as unknown as RealtimeSource} />);
	await act(async () => {
		await Promise.resolve();
	});
	expect(ask).toHaveBeenCalledWith(true);
};
const MISSING = /Your Immich server does not offer this for now\. It needs Immich 3\.0 or later, and an administrator turns on real-time transcoding in Administration, Settings, Video Transcoding Settings\./;

beforeEach(() => localStorage.clear());

test('three values in plain words, "Original when the TV can play it" first; the choice is kept', async () => {
	await show('on');
	expect(screen.getAllByRole('listitem').map((item) => item.textContent)).toEqual(['Original when the TV can play it', 'Always let the server convert videos', 'Never']);
	expect(mockDropdown.selected).toBe(0);
	act(() => mockDropdown.onSelect?.({selected: 1}));
	expect(conversionSetting()).toBe('always');
	expect(mockDropdown.selected).toBe(1);
});

test('a server that offers it: what it does, and that 360° and 3D videos keep their original', async () => {
	await show('on');
	expect(screen.getByText(/without keeping a copy of it\. 360° and 3D videos always play from the original file\./)).toBeTruthy();
	expect(screen.getByText(/turn off hardware decoding/)).toBeTruthy();
	expect(screen.queryByText(MISSING)).toBeNull();
});

test.each(['off', 'absent'] as RealtimeOffer[])('a server that does not (%s): what it needs and where', async (offer) => {
	await show(offer);
	expect(screen.getByText(MISSING)).toBeTruthy();
});

test('a server that does not answer: nothing is claimed about it', async () => {
	await show('unknown');
	expect(screen.queryByText(MISSING)).toBeNull();
});
