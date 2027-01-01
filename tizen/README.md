# Immuch360 for Samsung TVs (Tizen)

The Samsung TV app is the LG webOS app of `../webos/`, the same bundle, packaged as a Tizen web app for Samsung TVs
with Tizen 5.5 and later (2020 TVs on). The app finds the TV it runs on at run time (`webos/src/platform/`).

| Path | What it is |
| --- | --- |
| `config.xml` | the widget: ids `Immuch360T` and `Immuch360T.Immuch360`, Tizen 5.5, three privileges, the access policy and the content security policy |
| `icon.png` | the icon of the TV's Apps panel, 512 x 423 |
| `tools/build-wgt.mjs` | the package folder made from `webos/dist` (`npm run pack-p`) |
| `tools/check-wgt.mjs` | the checks of a .wgt before it is offered |
| `tools/install-cli.sh`, `tools/package-ci.sh` | the Tizen command line tools in CI, and the signature with a throwaway certificate |
| `tools/cert-dates.mjs` | the end dates of the certificates of that signature |
| `test/tools.test.mjs`, `test/package-ci.test.mjs` | the tests of the tools (`node --test tizen/test/*.test.mjs`) |
| `test/e2e/` | the end to end test in Chromium 69, 76, 94 and a current Chrome, against a fake Immich server and a fake Plex |

## Build the folder

```bash
cd webos
npm ci
npm run pack-p
node ../tizen/tools/build-wgt.mjs --dist dist --out ../tizen/build/wgt              # the package published on GitHub
node ../tizen/tools/build-wgt.mjs --dist dist --out ../tizen/build/wgt --store      # the package for the Samsung store
```

`--version 1.0.0` gives the version written into `config.xml` (else the one of `tizen/config.xml`). The Tizen command
line tools then sign the folder into a .wgt; `node tizen/tools/check-wgt.mjs <file.wgt> --version <x.y.z>` checks it,
with `--store` for the package of the Samsung store.

## The signature of the .wgt of a GitHub release

The workflow signs the .wgt with a certificate made for that one run and thrown away, to prove that the official Tizen
tools accept the package. It does not replace yours: sign the .wgt again with a Samsung certificate that lists the DUID
of your TV, with [Apps2Samsung](https://github.com/Apps2Samsung/Apps2Samsung) or Tizen Studio, as the
[install steps](../README.md#samsung-tvs-tizen) say.

`install-cli.sh` takes two downloads of Samsung's, pinned by size and SHA-256: the SDK installer of November 2025 and
the package `certificate-generator` 0.1.6 of December 2026, since the developer CA of that installer ended on 1 January
2027. The certificates of the signature end on these dates:

| Certificate | End |
| --- | --- |
| Tizen Studio Public Signer, the distributor | 24 October 2032 |
| Tizen Studio Public CA Class, its CA | 25 October 2032 |
| the author certificate of the run (`tz cert`) | ten years after the run |
| Tizen Developers CA, its CA | 7 December 2041 |

The package job says these dates in its log, shows a warning from 90 days before the first of them (26 July 2032) and
fails once one has passed. The package for the Samsung store is signed outside GitHub with other certificates.

## The package for the Samsung store

The Samsung store gets the same files as the package published on GitHub, with `config.xml` the same (version, ids,
privileges), and one mark in `index.html`: `<meta name="immuch360-build" content="samsung-store">`, written by
`build-wgt.mjs --store`. The app reads it (`webos/src/platform/features.ts`, `packageBuild` and `videoTurnByHand`):
in that package a playing video offers no "Turn the picture" nor "Fit the picture", Up opens no bar on a video, the
yellow and blue keys leave a video alone, and a turn chosen by hand in another package is not applied. The store texts
describe no turn of a video, since Samsung's AVPlay does not turn the picture on every model (issue 17). The turn the
app gives an upright video by itself stays, and photos still turn with the Rotate button and the yellow and blue keys.

To make it, dispatch `.github/workflows/immuch360-tizen.yml` on the branch to package with `version` set to the store
version and `store` on. Its end to end runs then expect the store package (they fail on the other one), and
`check-wgt.mjs --store` checks the mark of the signed test package. The `tizen-wgt-folder` artifact is the folder to
sign with the store certificate, outside GitHub. Pushes, pull requests and the GitHub pre-releases
(`immuch360-tizen-release.yml`) leave `store` off and keep the buttons.

## A guard in a bundled dependency

`webos/tools/patch-dependencies.mjs` guards the scroll listener of Enact's `@enact/ui/useScroll/useScroll.js` in
`node_modules`: a scroll event queued on a page that has just closed read the bounds of nothing ("Cannot read property
'maxTop' of undefined", seen once in the Chromium 76 end to end run of tizen-v0.5.0). `npm ci` runs it (postinstall),
and so do `npm run pack`, `pack-p`, `serve`, `watch` and `npm test`; `--check` fails when the guard is missing, and the
tool fails when an update of Enact changes the text it guards.
