// Immuch360: the rail is as wide as its labels need in the language in use (NavigationRail.module.less), wider than the
// scale gives for "Netzwerkfreigaben" or once the TV's font is in: the pages get the width the rail leaves, at once and
// when a font comes in.
import React from 'react';
import {act, render, screen} from '@testing-library/react';
import {NAVIGATION_RAIL_ID} from '../utils/constants';
import AppLayout from './AppLayout';

jest.mock('../immuch360/plex/PlexPanel', () => ({
	__esModule: true,
	default: ({contentWidth}: {contentWidth: number}) => <div data-testid="plex" data-width={contentWidth} />,
}));

const noop = () => {};
let railWidth = 0;
const realRect = HTMLElement.prototype.getBoundingClientRect;

beforeEach(() => {
	(window as {tizen?: unknown}).tizen = {application: {}};
	Object.defineProperty(window, 'innerWidth', {value: 1920, configurable: true});
	HTMLElement.prototype.getBoundingClientRect = function (this: HTMLElement) {
		if (this.id === NAVIGATION_RAIL_ID) return {width: railWidth, height: 1080, top: 0, left: 0, right: railWidth, bottom: 1080, x: 0, y: 0, toJSON: () => ({})};
		return realRect.call(this);
	};
});

afterEach(() => {
	HTMLElement.prototype.getBoundingClientRect = realRect;
	delete (window as {tizen?: unknown}).tizen;
	delete (document as {fonts?: unknown}).fonts;
});

const widthGiven = () => Number(screen.getByTestId('plex').getAttribute('data-width'));

test('the pages get the window less the rail as it is laid out', () => {
	railWidth = 230;
	render(<AppLayout serverless onOpenAccount={noop} accountLetter="+" accountGradient="#3a3e46" />);
	expect(widthGiven()).toBe(1920 - 230);
});

test('a font that comes in and widens the rail gives the pages the width left', () => {
	const fonts = new EventTarget();
	Object.defineProperty(document, 'fonts', {value: fonts, configurable: true});
	railWidth = 200;
	render(<AppLayout serverless onOpenAccount={noop} accountLetter="+" accountGradient="#3a3e46" />);
	expect(widthGiven()).toBe(1720);
	railWidth = 260;
	act(() => {
		fonts.dispatchEvent(new Event('loadingdone'));
	});
	expect(widthGiven()).toBe(1660);
});
