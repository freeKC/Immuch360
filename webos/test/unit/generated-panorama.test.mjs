// The label of a 360° panorama made on a computer (src/immuch360/sphere/generated.ts), against the packets the Flutter
// app's own tests read (mobile/test/fixtures/ai_immersive/xmp_v1_*_sample.xmp), with the cases of
// mobile/test/presentation/widgets/asset_viewer/panorama_generated_test.dart: the kind, the origin, where the photo
// lies, a newer format, the outline of the photo and where the sphere of the TV shows it.

import {describe, test} from 'node:test';
import assert from 'node:assert/strict';
import {Buffer} from 'node:buffer';
import {readFileSync} from 'node:fs';
import {
	GENERATED_HEAD_LENGTH,
	generatedPanoramaOfHead,
	generatedPanoramaOfPacket,
	photoRegionOutline,
	projectSpherePoint,
	xmpUnescape,
} from '../../src/immuch360/sphere/generated.ts';
import {viewToSphereColumns} from '../../src/immuch360/sphere/SphereRenderer.ts';

const fixture = (name) => readFileSync(new URL(`../../../mobile/test/fixtures/ai_immersive/${name}`, import.meta.url), 'utf8');
const panorama = fixture('xmp_v1_panorama_sample.xmp');
const stereo = fixture('xmp_v1_stereo_panorama_sample.xmp');
const withField = (packet, name, value) => packet.replace(new RegExp(`Immuch360:${name}="[^"]*"`), `Immuch360:${name}="${value}"`);

/** The head of a JPEG that carries [packet] in its APP1 segment, after [before] bytes of other segments */
function jpegHead(packet, before = 2000) {
	const xmp = Buffer.from(`http://ns.adobe.com/xap/1.0/\0${packet}`, 'utf8');
	const app1 = Buffer.alloc(4);
	app1.writeUInt16BE(0xffe1, 0);
	app1.writeUInt16BE(xmp.length + 2, 2);
	const filler = Buffer.alloc(before, 0x20);
	return new Uint8Array(Buffer.concat([Buffer.from([0xff, 0xd8]), filler, app1, xmp, Buffer.alloc(4000, 0xaa)]));
}

describe('our packet of a panorama', () => {
	test('a panorama generated beyond the edges of a photo: "360° AI", the photo at the centre column', () => {
		assert.deepEqual(generatedPanoramaOfPacket(panorama), {
			kind: 'panorama360',
			generated: true,
			estimatedRelief: false,
			region: {yaw: 0, pitch: 0, hfov: 65.4, vfov: 50.6},
		});
	});

	test('its 3D version: generated too, the same photo', () => {
		const info = generatedPanoramaOfPacket(stereo);
		assert.equal(info.kind, 'stereoPanorama360');
		assert.equal(info.generated, true);
		assert.deepEqual(info.region, {yaw: 0, pitch: 0, hfov: 65.4, vfov: 50.6});
	});

	test('the 3D version of a 360° photo of the user: its relief estimated by AI, nothing invented', () => {
		const info = generatedPanoramaOfPacket(withField(stereo, 'Origin', 'EstimatedDepth'));
		assert.equal(info.generated, false);
		assert.equal(info.estimatedRelief, true);
	});

	test('a photo turned right of the centre column and looking up', () => {
		const turned = withField(withField(panorama, 'PhotoYaw', '30.0'), 'PhotoPitch', '10.0');
		assert.deepEqual(generatedPanoramaOfPacket(turned).region, {yaw: 30, pitch: 10, hfov: 65.4, vfov: 50.6});
	});

	test('a packet of a newer format keeps its label but not the place of its photo', () => {
		const info = generatedPanoramaOfPacket(withField(panorama, 'FormatVersion', '2'));
		assert.equal(info.generated, true);
		assert.equal(info.region, null);
	});

	test('nothing to say: another kind, another origin, no packet of ours, a region missing', () => {
		assert.equal(generatedPanoramaOfPacket(withField(panorama, 'Kind', 'StereoPhoto')), null);
		assert.equal(generatedPanoramaOfPacket(withField(panorama, 'Origin', 'Unknown')), null);
		assert.equal(generatedPanoramaOfPacket(withField(panorama, 'Origin', 'EstimatedDepth')), null, 'a flat panorama has no relief');
		assert.equal(generatedPanoramaOfPacket(panorama.replace('http://ns.aprogsys.com/immuch360/1.0/', 'http://example.com/other/')), null);
		assert.equal(generatedPanoramaOfPacket(withField(panorama, 'PhotoHfov', '')).region, null);
	});

	test('another prefix, and the fields written as elements', () => {
		const other = panorama.split('Immuch360:').join('i360:').replace('xmlns:Immuch360=', 'xmlns:i360=');
		assert.equal(generatedPanoramaOfPacket(other).generated, true);
		const elements = panorama
			.replace('\n    Immuch360:Kind="Panorama360"', '')
			.replace('</rdf:Description>', '<Immuch360:Kind>Panorama360</Immuch360:Kind></rdf:Description>');
		assert.equal(generatedPanoramaOfPacket(elements).kind, 'panorama360');
		assert.equal(xmpUnescape('X8tYgvibyzHDDN2yXGU/ft1XxeM&#x3D; &amp; &lt;&#65;'), 'X8tYgvibyzHDDN2yXGU/ft1XxeM= & <A');
	});

	test('found in the head of a JPEG, within the 128 KiB read', () => {
		const head = jpegHead(panorama);
		assert.ok(head.length < GENERATED_HEAD_LENGTH);
		assert.equal(generatedPanoramaOfHead(head).generated, true);
		// A packet of another kind first, ours after it
		const two = jpegHead(`${withField(panorama, 'Kind', 'StereoPhoto')}${stereo}`);
		assert.equal(generatedPanoramaOfHead(two).kind, 'stereoPanorama360');
		assert.equal(generatedPanoramaOfHead(jpegHead('<x:xmpmeta xmlns:x="adobe:ns:meta/"></x:xmpmeta>')), null);
		assert.equal(GENERATED_HEAD_LENGTH, 128 * 1024);
	});
});

describe('the outline of the photo', () => {
	test('four arcs whose ends meet at the corners of the photo', () => {
		const arcs = photoRegionOutline({yaw: 0, pitch: 0, hfov: 90, vfov: 60}, 8);
		assert.equal(arcs.length, 4);
		for (const arc of arcs) assert.equal(arc.length, 9);
		for (let k = 0; k < 4; k++) {
			const end = arcs[k].at(-1);
			const next = arcs[(k + 1) % 4][0];
			assert.ok(Math.abs(end.longitude - next.longitude) < 1e-9 && Math.abs(end.latitude - next.latitude) < 1e-9);
		}
		// The middle of the left and right edges: half the horizontal field of view either side, on the horizon
		assert.ok(Math.abs(arcs[1][4].longitude - 45) < 1e-9 && Math.abs(arcs[1][4].latitude) < 1e-9);
		assert.ok(Math.abs(arcs[3][4].longitude + 45) < 1e-9);
		// The top edge of a wide photo bends up towards its middle: an arc of a great circle
		assert.ok(arcs[0][4].latitude > arcs[0][0].latitude);
		assert.ok(Math.abs(arcs[0][4].latitude - 30) < 1e-9);
	});

	test('the outline of a photo turned right and up moves with it', () => {
		const arcs = photoRegionOutline({yaw: 30, pitch: 10, hfov: 40, vfov: 30}, 2);
		const middle = (a, b) => ({longitude: (a.longitude + b.longitude) / 2, latitude: (a.latitude + b.latitude) / 2});
		const centre = middle(arcs[0][1], arcs[2][1]);
		assert.ok(Math.abs(centre.longitude - 30) < 1);
		assert.ok(Math.abs(centre.latitude - 10) < 1);
	});
});

describe('where the sphere of the TV shows a point', () => {
	const view = {yaw: 30, pitch: 10, fov: 90};
	test('the centre of the view, a point out of view, the top of the view, the right of it', () => {
		const centre = projectSpherePoint({longitude: 30, latitude: 10}, view, 800, 600);
		assert.ok(Math.abs(centre.x - 400) < 1e-9 && Math.abs(centre.y - 300) < 1e-9);
		assert.equal(projectSpherePoint({longitude: 120, latitude: 0}, {yaw: 30, pitch: 0, fov: 90}, 800, 600), null);
		const up = projectSpherePoint({longitude: 0, latitude: 45}, {yaw: 0, pitch: 0, fov: 90}, 800, 600);
		assert.ok(Math.abs(up.x - 400) < 1e-9 && Math.abs(up.y) < 1e-9);
		assert.ok(projectSpherePoint({longitude: 20, latitude: 0}, {yaw: 0, pitch: 0, fov: 90}, 800, 600).x > 400);
	});

	test('the pixel the renderer samples for a direction is the one the outline puts it at', () => {
		// The renderer's ray of a pixel (SphereRenderer.ts: position, uTanHalfFov, uViewToSphere, then atan and asin)
		const width = 1920;
		const height = 1080;
		for (const look of [view, {yaw: -150, pitch: -40, fov: 60}, {yaw: 179, pitch: 75, fov: 100}]) {
			const m = viewToSphereColumns(look.yaw, look.pitch);
			const tanHalf = Math.tan((look.fov * Math.PI) / 360);
			for (const [px, py] of [[960, 540], [100, 80], [1800, 1000], [1500, 200]]) {
				const position = [(px / width) * 2 - 1, 1 - (py / height) * 2];
				const ray = [position[0] * tanHalf * (width / height), position[1] * tanHalf, 1];
				// Column major, as WebGL takes it
				const d = [0, 1, 2].map((row) => m[row] * ray[0] + m[3 + row] * ray[1] + m[6 + row] * ray[2]);
				const length = Math.hypot(d[0], d[1], d[2]);
				const point = {longitude: (Math.atan2(d[0], d[2]) * 180) / Math.PI, latitude: (Math.asin(d[1] / length) * 180) / Math.PI};
				const back = projectSpherePoint(point, look, width, height);
				// The matrix goes to WebGL in 32 bit floats: a hundredth of a pixel
				assert.ok(Math.abs(back.x - px) < 0.01 && Math.abs(back.y - py) < 0.01, `${JSON.stringify(look)} ${px},${py}: ${JSON.stringify(back)}`);
			}
		}
	});
});
