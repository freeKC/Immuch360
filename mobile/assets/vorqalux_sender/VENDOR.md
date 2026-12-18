# VORQALUX's web sender, vendored

The emitter of "Send by light": the element `<vorqalux-sender>` of VORQALUX (Apache License 2.0, Copyright 2026
APROGSYS, https://vorqalux.com, https://github.com/freeKC/VORQALUX), shown by the app's own page
(`mobile/assets/light_page/`) in the web views the app already has. Nothing of it is changed here.

| | |
| --- | --- |
| Release | `web-v0.3.0` ("VORQALUX Web sender 0.3.0", published 17 December 2026), commit 1a011c5022 |
| Archive | `vorqalux-sender-0.3.0.zip`, 440,631 bytes, 9 entries |
| Archive SHA-256 | `2d1361f8e8412560de2aa6bf378a9cb23716a50968f948a39cee0c644cc737e0` (the digest GitHub gives for the asset, and the file downloaded) |
| From | https://github.com/freeKC/VORQALUX/releases/download/web-v0.3.0/vorqalux-sender-0.3.0.zip, downloaded without credentials on 18 December 2026 |

The three files the app takes from the archive's folder `vorqalux-sender-0.3.0/`, byte for byte (`.gitattributes`:
`-text`, so that no checkout changes their line endings):

| File | Bytes | SHA-256 |
| --- | ---: | --- |
| `web-v0.3.0/vorqalux-sender.js` | 58,034 | `6e2cbf03b867937ac80229aee96d77899a74395e9a74342b78134c1795c66c10` |
| `web-v0.3.0/vorqalux-sender.wasm` | 890,535 | `b659edb75ae6b8ebfd90753fa81878475f7eda317afb22ba8323fdec4c715ec6` |
| `web-v0.3.0/vorqalux-sender-notice.txt` | 84,029 | `9836c688037e47813d1836ed5a12513d61d127cc00aacbeb034dfeb083aa4ae7` |

`mobile/test/light_send/vorqalux_sender_vendor_test.dart` fails when a byte of them differs. The other entries of the
archive (its demonstration pages, `readme.txt`, `sample.txt`) are not taken.

The notice is VORQALUX's licence notice and the notices of the 25 components linked into the WebAssembly module; the app
shows it as it is on its licence page. Its first line says "EXPERIMENTAL" in French and English: it is VORQALUX's text,
not the app's, and is not rewritten here.

These files ship in the builds published on GitHub only, with the switch of the light transfer
(`.github/desktop/light_link_switch.py on`, which declares this folder and `assets/light_page/` in `pubspec.yaml`); the
store builds leave them out. A new release of the sender comes in a lot of its own (a new folder `web-vX`, this table,
the hashes of the test, the capture proof), never automatically.
