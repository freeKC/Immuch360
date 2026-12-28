// Immuch360: a scroll event that reaches a page once it is gone. The Chromium 76 end to end run of tizen-v0.5.0 (1 Dec
// 2026, attempt 1) failed once on "Cannot read property 'maxTop' of undefined": the scroll listener of Enact's useScroll
// (@enact/ui/useScroll/useScroll.js, onScroll then setScrollTop) ran after React had let go of the page's content (the
// listener goes in a passive effect, the content's handle in the commit), and read the bounds of nothing. A browser
// may fire a scroll event it queued on a node that has just left the page, so an old TV could hit it too.
// webos/tools/patch-dependencies.mjs guards that listener; here the event comes in the same gap, deterministically: a
// sibling after the page fires it from its layout cleanup, which React runs once it has let go of the page's handles
// and before the page's passive cleanup takes the listener off.
import React, {useLayoutEffect} from 'react';
import {render, screen} from '@testing-library/react';
import {Page} from './Page';

/** Fires a scroll event, the content scrolled down, at each of the [page]'s elements when it unmounts */
const LateScroll: React.FC<{page: {elements: Element[]}}> = ({page}) => {
	useLayoutEffect(
		() => () => {
			// They have left the document by now, as the content of a screen just closed
			for (const element of page.elements) {
				Object.defineProperty(element, 'scrollTop', {configurable: true, value: 300});
				element.dispatchEvent(new Event('scroll'));
			}
		},
		[page]
	);
	return null;
};

test('a scroll event that comes once a page has left the screen is dropped, without an exception', () => {
	const errors: string[] = [];
	const onError = (event: ErrorEvent) => {
		errors.push(String(event.error?.message ?? event.message));
		event.preventDefault();
	};
	window.addEventListener('error', onError);
	const consoleError = jest.spyOn(console, 'error').mockImplementation(() => {});
	try {
		const page: {elements: Element[]} = {elements: []};
		const {unmount} = render(
			<>
				<Page spotlightId="late-scroll" title="Films">
					<div style={{height: 5000}}>A long list</div>
				</Page>
				<LateScroll page={page} />
			</>
		);
		expect(screen.getByText('A long list')).toBeTruthy();
		page.elements = Array.from(document.body.querySelectorAll('*'));
		unmount();
		expect(errors).toEqual([]);
	} finally {
		window.removeEventListener('error', onError);
		consoleError.mockRestore();
	}
});
