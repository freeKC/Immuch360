// The app's own API code against real Immich servers: the sign in, what the sign in page reads, the version rule, the
// search, the whole sync stream and the updates the viewer sends, with the generated client of the app (built from the
// 3.4.3 OpenAPI spec) and its compatibility patches. Run only by hand, on a machine with test servers (the build host
// ai1, lot IMMICH-4-READY): IMMUCH_LIVE_IMMICH lists env files written by the seed of the compat server (URL, email,
// password; never printed), separated by commas. Without it every test is skipped.
//
//   IMMUCH_LIVE_IMMICH=$HOME/immich4-ready/secrets-2384.env,$HOME/immich4-ready/secrets-2385.env \
//     flutter test test/infrastructure/immich_server_live_test.dart

import 'dart:io';

import 'package:drift/drift.dart' show DatabaseConnection;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:immich_mobile/data/db/main/database.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/domain/models/sync_event.model.dart';
import 'package:immich_mobile/infrastructure/repositories/network.repository.dart';
import 'package:immich_mobile/infrastructure/repositories/search_api.repository.dart';
import 'package:immich_mobile/infrastructure/repositories/sync_api.repository.dart';
import 'package:immich_mobile/infrastructure/repositories/user_api.repository.dart';
import 'package:immich_mobile/models/search/search_filter.model.dart';
import 'package:immich_mobile/repositories/asset_api.repository.dart';
import 'package:immich_mobile/repositories/auth_api.repository.dart';
import 'package:immich_mobile/repositories/folder_api.repository.dart';
import 'package:immich_mobile/repositories/partner_api.repository.dart';
import 'package:immich_mobile/services/api.service.dart';
import 'package:immich_mobile/services/server_info.service.dart';
import 'package:immich_mobile/utils/option.dart';
import 'package:immich_mobile/utils/semver.dart';
import 'package:immich_mobile/utils/version_compatibility.dart';
import 'package:openapi/api.dart' hide SearchFilter;

/// The version of the app the stores have today, whose major is behind an Immich 4 server
const _appVersion = SemVer(major: 3, minor: 4, patch: 8);

/// Adds the access token of the sign in to every request, as the native HTTP client of the app does
class _SignedInClient extends http.BaseClient {
  _SignedInClient(this._inner);

  final http.Client _inner;
  String? token;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    final token = this.token;
    if (token != null) {
      request.headers['Authorization'] = 'Bearer $token';
    }
    return _inner.send(request);
  }
}

Map<String, String> _readEnv(String path) => {
  for (final line in File(path).readAsLinesSync())
    if (line.contains('=') && !line.trimLeft().startsWith('#'))
      line.substring(0, line.indexOf('=')).trim(): line.substring(line.indexOf('=') + 1).trim(),
};

void main() {
  final files = (Platform.environment['IMMUCH_LIVE_IMMICH'] ?? '').split(',').where((f) => f.trim().isNotEmpty);
  if (files.isEmpty) {
    test('Immich servers', () {}, skip: 'set IMMUCH_LIVE_IMMICH to the env files of the test servers');
    return;
  }

  for (final file in files) {
    final env = _readEnv(file.trim());
    final url = env['IMMUCH_COMPAT_URL_WSL']!;

    group('Immich at $url', () {
      late http.Client inner;
      late _SignedInClient client;
      late ApiService api;
      late Drift db;
      late SemVer serverVersion;

      setUpAll(() async {
        inner = http.Client();
        client = _SignedInClient(inner);
        NetworkRepository.client = client;
        api = ApiService();
        // The address typed on the sign in page: /.well-known/immich, then the ping of the API
        final endpoint = await api.resolveEndpoint(url);
        expect(endpoint, '$url/api');
        api.setEndpoint(endpoint);
        db = Drift(DatabaseConnection(NativeDatabase.memory(), closeStreamsSynchronously: true));

        final login = await AuthApiRepository(api).login(env['IMMUCH_COMPAT_EMAIL']!, env['IMMUCH_COMPAT_PASSWORD']!);
        client.token = login.accessToken;
      });

      tearDownAll(() async {
        await db.close();
        inner.close();
      });

      test('the sign in page reads the version, the features and the config, and warns of nothing', () async {
        final info = ServerInfoService(api, db.backupRepository);
        final version = await info.getServerVersion();
        final features = await info.getServerFeatures();
        final config = await info.getServerConfig();
        expect(version, isNotNull, reason: 'GET /server/version read by the app');
        expect(features, isNotNull, reason: 'GET /server/features read by the app');
        expect(config, isNotNull, reason: 'GET /server/config read by the app');
        expect(features!.passwordLogin, isTrue);
        serverVersion = version!;
        // ignore: avoid_print
        print('server $url: $serverVersion');

        expect(
          getVersionCompatibilityMessage(serverVersion: serverVersion, appVersion: _appVersion),
          isNull,
          reason: 'app $_appVersion on Immich $serverVersion',
        );
        expect(await info.getDiskInfo(), isNotNull, reason: 'GET /server/storage');
      });

      test('the user, the partners and the folders', () async {
        final user = await UserApiRepository(api.usersApi).getMyUser();
        expect(user?.email, env['IMMUCH_COMPAT_EMAIL']);
        final partners = await api.partnersApi.getPartners(PartnerDirection.sharedBy);
        expect(partners, isNotNull);
        expect(await FolderApiRepository(api.viewApi).getAllUniquePaths(), isNotEmpty);
      });

      test('the search by file name finds the photo, and the search with no hit answers an empty page', () async {
        final search = SearchApiRepository(api.searchApi);
        const filter = SearchFilter(
          filename: 'pano_lilienstein',
          people: {},
          location: SearchLocationFilter(),
          camera: SearchCameraFilter(),
          date: SearchDateFilter(),
          display: SearchDisplayFilters(isNotInAlbum: false, isArchive: false, isFavorite: false),
          rating: SearchRatingFilter(),
          mediaType: AssetType.other,
        );
        final found = await search.search(filter, 1);
        expect(found?.assets.items.map((asset) => asset.originalFileName), contains('pano_lilienstein.jpg'));

        final none = await search.search(filter.copyWith(filename: 'no-such-file-name-anywhere'), 1);
        expect(none?.assets.items, isEmpty);
      });

      test('the whole sync stream parses, with the types the app asks for this server', () async {
        final events = <SyncEvent>[];
        await SyncApiRepository(api).streamChanges(
          (batch, abort, reset) async => events.addAll(batch),
          serverVersion: SemVer(major: serverVersion.major, minor: serverVersion.minor, patch: serverVersion.patch),
          httpClient: client,
        );
        final types = {for (final event in events) event.type};
        // ignore: avoid_print
        print('sync stream of $url: ${events.length} events, ${types.map((type) => type.toJson()).toList()..sort()}');
        expect(types, containsAll([SyncEntityType.authUserV2, SyncEntityType.assetV2, SyncEntityType.albumV2]));
        expect(types, isNot(contains(SyncEntityType.assetV1)), reason: 'the version 1 assets are gone in 4.0');
      });

      test('the viewer\'s updates: description, rating, favorite, and the partner in the timeline', () async {
        final assets = AssetApiRepository(api.assetsApi, api.stacksApi, api.trashApi);
        final found = await api.searchApi.searchAssets(
          MetadataSearchDto(
            originalFileName: const Optional.present('flat_wide_street_01'),
            size: const Optional.present(1),
          ),
        );
        final id = found!.assets.items.single.id;

        await assets.updateDescription(id, 'Checked by Immuch360');
        await assets.updateRating(id, 4);
        await assets.update([id], isFavorite: const Option.some(true));
        final changed = await api.assetsApi.getAssetInfo(id);
        expect(changed?.exifInfo.orElse(null)?.description.orElse(null), 'Checked by Immuch360');
        expect(changed?.exifInfo.orElse(null)?.rating.orElse(null), 4);
        expect(changed?.isFavorite, isTrue);

        await assets.updateDescription(id, '');
        await assets.updateRating(id, null);
        await assets.update([id], isFavorite: const Option.some(false));
        final back = await api.assetsApi.getAssetInfo(id);
        expect(back?.isFavorite, isFalse);
        expect(back?.exifInfo.orElse(null)?.rating.orElse(null), isNull);

        // The partner who shares with the user: the one whose photos the timeline may show
        final partner = (await api.partnersApi.getPartners(PartnerDirection.sharedWith))!.single;
        final partners = PartnerApiRepository(api.partnersApi);
        expect((await partners.update(partner.id, inTimeline: true)).inTimeline, isTrue);
        expect((await partners.update(partner.id, inTimeline: false)).inTimeline, isFalse);
      });
    });
  }
}
