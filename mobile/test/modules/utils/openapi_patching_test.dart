import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/utils/openapi_patching.dart';
import 'package:openapi/api.dart';

void main() {
  group('Test OpenApi Patching', () {
    test('upgradeDto', () {
      dynamic value;
      String targetType;

      targetType = 'UserPreferencesResponseDto';
      value = jsonDecode("""
{
  "download": {
    "archiveSize": 4294967296,
    "includeEmbeddedVideos": false
  }
}
""");

      upgradeDto(value, targetType);
      expect(value['tags'], TagsResponse(enabled: false, sidebarWeb: false).toJson());
      expect(value['download']['includeEmbeddedVideos'], false);
    });

    test('addDefault', () {
      final dynamic value = jsonDecode("""
{
  "download": {
    "archiveSize": 4294967296,
    "includeEmbeddedVideos": false
  }
}
""");
      String keys = 'download.unknownKey';
      dynamic defaultValue = 69420;

      addDefault(value, keys, defaultValue);
      expect(value['download']['unknownKey'], 69420);

      keys = 'alpha.beta';
      defaultValue = 'gamma';
      addDefault(value, keys, defaultValue);
      expect(value['alpha']['beta'], 'gamma');
    });

    test('addDefault with null', () {
      final dynamic value = jsonDecode("""
{
  "download": {
    "archiveSize": 4294967296,
    "includeEmbeddedVideos": false
  }
}
""");
      expect(value['download']['unknownKey'], isNull);
    });
  });

  // Answers of an Immich 4.0.0-rc.3 server (the API of 4.0.0 is the same), recorded on 18 December 2026 for the lot
  // IMMICH-4-READY. 4.0 dropped fields that the client of the app, generated from the 3.4.3 spec, requires: the search
  // answers no albums, no facets and no total any more (upstream pull request 33988), the features no backups flag
  // (33978). The patches give them the value a 3.4 server would have given, so that the client reads both servers
  group('Immich 4.0 answers', () {
    test('the search of a 4.0 server, without its albums, facets and total', () {
      final value = jsonDecode('''
{
  "assets": {
    "count": 1,
    "items": [
      {
        "id": "4f8a12e5-cc9e-4cfd-a2de-2574ef78335b",
        "createdAt": "2026-12-18T07:16:06.720Z",
        "ownerId": "8868b735-5368-467b-9449-27e33ffeed20",
        "libraryId": null,
        "type": "IMAGE",
        "originalPath": "/data/upload/8868b735-5368-467b-9449-27e33ffeed20/53/e9/53e99af0-b593-4b5c-b627-f618af46cc8b.jpg",
        "originalFileName": "pano_lilienstein.jpg",
        "originalMimeType": "image/jpeg",
        "thumbhash": "H+gRNIJ2eId/h3eJd5Z3cHQFdw==",
        "fileCreatedAt": "2024-03-16T09:12:00.000Z",
        "fileModifiedAt": "2024-03-16T09:12:00.000Z",
        "localDateTime": "2024-03-16T10:12:00.000Z",
        "updatedAt": "2026-12-18T07:16:38.187Z",
        "isFavorite": false,
        "isArchived": false,
        "isTrashed": false,
        "visibility": "timeline",
        "duration": null,
        "livePhotoVideoId": null,
        "people": [],
        "checksum": "vWnhH8htlx3Ozai6TMuZ5i9qWY0=",
        "isOffline": false,
        "hasMetadata": true,
        "duplicateId": null,
        "width": 8192,
        "height": 4096,
        "isEdited": false
      }
    ],
    "nextPage": null,
    "nextCursor": null
  }
}
''');

      final search = SearchResponseDto.fromJson(value)!;
      expect(search.assets.items.single.originalFileName, 'pano_lilienstein.jpg');
      expect(search.assets.count, 1);
      expect(search.assets.total, 1, reason: 'a 3.4 server counted the items of the page');
      expect(search.assets.facets, isEmpty);
      expect(search.assets.nextPage, isNull);
      expect(search.albums.items, isEmpty);
      expect(search.albums.total, 0);
    });

    test('a search with no hit, and a page with a next one', () {
      final empty = SearchResponseDto.fromJson(
        jsonDecode('{"assets": {"count": 0, "items": [], "nextPage": null, "nextCursor": null}}'),
      )!;
      expect(empty.assets.items, isEmpty);
      expect(empty.assets.total, 0);

      final page = SearchAssetResponseDto.fromJson(
        jsonDecode('{"count": 0, "items": [], "nextPage": "2", "nextCursor": "abc"}'),
      )!;
      expect(page.nextPage, '2');
      expect(page.nextCursor, 'abc');
    });

    test('a 3.4 search keeps its own albums and total', () {
      final search = SearchResponseDto.fromJson(
        jsonDecode('''
{
  "albums": {"total": 0, "count": 0, "items": [], "facets": []},
  "assets": {"total": 250, "count": 0, "items": [], "facets": [], "nextPage": "2", "nextCursor": null}
}
'''),
      )!;
      expect(search.assets.total, 250);
      expect(search.assets.nextPage, '2');
    });

    test('the features of a 4.0 server, without the backups flag', () {
      final features = ServerFeaturesDto.fromJson(
        jsonDecode('''
{"smartSearch": false, "facialRecognition": false, "duplicateDetection": false, "map": true,
 "reverseGeocoding": true, "importFaces": false, "sidecar": true, "search": true, "trash": true, "oauth": false,
 "oauthAutoLaunch": false, "ocr": false, "passwordLogin": true, "configFile": false, "email": false,
 "realtimeTranscoding": false}
'''),
      )!;
      expect(features.passwordLogin, isTrue);
      expect(features.backups, isFalse);
    });

    test('the version of a 4.0.0-rc.3 server and its feature level 5', () {
      final version = ServerVersionResponseDto.fromJson(
        jsonDecode('{"major": 4, "minor": 0, "patch": 0, "prerelease": 3, "featureLevel": 5}'),
      )!;
      expect((version.major, version.prerelease, version.featureLevel), (4, 3, 5));
    });
  });
}
