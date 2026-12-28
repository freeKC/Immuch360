// Immuch360: the width of the pages follows the rail of each package (the 1280x720 one included)
import ri from '@enact/ui/resolution';
import {NAVIGATION_RAIL_ID} from './constants';
import {contentWidthNow} from './layout';

const screenTypes = [
	{name: 'hd', pxPerRem: 16, width: 1280, height: 720, aspectRatioName: 'hdtv'},
	{name: 'fhd', pxPerRem: 24, width: 1920, height: 1080, aspectRatioName: 'hdtv'},
	{name: 'uhd', pxPerRem: 48, width: 3840, height: 2160, aspectRatioName: 'hdtv', base: true},
];

function at(width: number, height: number): number {
	Object.defineProperty(window, 'innerWidth', {value: width, configurable: true});
	Object.defineProperty(window, 'innerHeight', {value: height, configurable: true});
	ri.defineScreenTypes(screenTypes);
	ri.init({measurementNode: window});
	return contentWidthNow();
}

describe('the width of the pages', () => {
	test('1920x1080: the window less a rail of 180 px', () => {
		expect(at(1920, 1080)).toBe(1740);
	});

	test('1280x720: the window less a rail of 144 px, wider than the scale alone gives (120) so that its labels fit', () => {
		expect(at(1280, 720)).toBe(1136);
	});
});

// Immuch360: the rail is as wide as its labels need in the language in use (NavigationRail.module.less), so that the
// pages take the width it leaves, not the one of the scale
describe('the width of the pages beside a rail its labels widened', () => {
	afterEach(() => document.getElementById(NAVIGATION_RAIL_ID)?.remove());

	const railOf = (width: number) => {
		const rail = document.createElement('div');
		rail.id = NAVIGATION_RAIL_ID;
		rail.getBoundingClientRect = () => ({width, height: 1080, top: 0, left: 0, right: width, bottom: 1080, x: 0, y: 0, toJSON: () => ({})});
		document.body.appendChild(rail);
	};

	test('1920x1080: the window less the rail as it is laid out (230 px for longer labels)', () => {
		railOf(230);
		expect(at(1920, 1080)).toBe(1690);
	});

	test('1280x720: the same, the rail of the package being the least it takes', () => {
		railOf(170);
		expect(at(1280, 720)).toBe(1110);
	});

	test('a rail not laid out yet (no width): the width of the scale', () => {
		railOf(0);
		expect(at(1920, 1080)).toBe(1740);
	});
});
