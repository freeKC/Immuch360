// The users of the app's database around a remote sync (issue 32). The only foreign key of remote_asset_entity is
// owner_id -> user_entity(id): a photo of the account whose own row is not in user_entity is refused with SQLite 787,
// the statement of the user's log (INSERT OR REPLACE ... ON CONFLICT("id") DO UPDATE, 41 parameters, with no
// duration, no deletion date, no live photo, no stack and no library). The signed-in account is always in
// auth_user_entity after a sign in or a restore, and gives that row when the server did not send it.

import 'package:drift/drift.dart' as drift;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/data/db/main/database.dart';
import 'package:immich_mobile/data/db/main/table/user/auth_user.drift.dart';
import 'package:immich_mobile/data/db/main/table/user/user.drift.dart';
import 'package:immich_mobile/domain/models/user.model.dart';
import 'package:immich_mobile/infrastructure/repositories/sync_session_users.dart';
import 'package:immich_mobile/infrastructure/repositories/sync_stream.repository.dart';
import 'package:openapi/api.dart';

const _owner = 'b6f1c2d4-5e6f-4a7b-8c9d-0e1f2a3b4c5d';

/// A camera photo of the account as the stream sends it, in the layout of the user's log (4096 x 3072, uploaded long
/// after it was taken, and nothing else set); the values are made up
SyncAssetV2 _cameraPhoto() => SyncAssetV2(
  id: '7c0e1d2f-3a4b-4c5d-8e6f-7a8b9c0d1e2f',
  checksum: 'q83vEjRWeJq83vEjRWeJq83vEjQ=',
  originalFileName: 'IMG_20231014_120000.jpg',
  type: AssetTypeEnum.IMAGE,
  ownerId: _owner,
  isFavorite: false,
  fileCreatedAt: DateTime.utc(2023, 10, 14, 10),
  fileModifiedAt: DateTime.utc(2023, 10, 14, 10, 0, 2),
  createdAt: DateTime.utc(2025, 3, 27, 15, 56),
  localDateTime: DateTime.utc(2023, 10, 14, 12),
  visibility: AssetVisibility.timeline,
  width: 4096,
  height: 3072,
  deletedAt: null,
  duration: null,
  libraryId: null,
  livePhotoVideoId: null,
  stackId: null,
  thumbhash: 'GxkOFYK3hqhAeId8eIiHeDlkYPdI',
  isEdited: false,
);

void main() {
  late Drift db;
  late SyncStreamRepository repository;

  setUp(() {
    db = Drift(drift.DatabaseConnection(NativeDatabase.memory(), closeStreamsSynchronously: true));
    repository = SyncStreamRepository(db);
  });

  tearDown(() => db.close());

  Future<void> signedInAs(String id, {String name = 'Main', AvatarColor color = AvatarColor.green}) => db
      .into(db.authUserEntity)
      .insert(
        AuthUserEntityCompanion.insert(
          id: id,
          name: name,
          email: 'main@example.org',
          avatarColor: color,
          hasProfileImage: const drift.Value(true),
          profileChangedAt: drift.Value(DateTime.utc(2025, 1, 2)),
        ),
      );

  test('the statement of the user\'s log: refused while the account\'s own row is missing (SQLite 787)', () async {
    // Another user of the server is there, as in his case: only the owner's own row counts
    await db.into(db.userEntity).insert(UserEntityCompanion.insert(id: 'other', name: 'Other', email: 'o@example.org'));

    await expectLater(
      repository.updateAssetsV2([_cameraPhoto()]),
      throwsA(
        isA<SqliteException>()
            .having((e) => e.extendedResultCode, 'extended code', 787)
            .having((e) => e.causingStatement, 'statement', startsWith('INSERT OR REPLACE INTO "remote_asset_entity"'))
            .having((e) => e.causingStatement, 'statement', contains('ON CONFLICT("id") DO UPDATE'))
            .having((e) => e.parametersToStatement, 'parameters', hasLength(41)),
      ),
    );
    expect(await db.select(db.remoteAssetEntity).get(), isEmpty);
  });

  test('the same statement passes once the signed-in account is written as a user', () async {
    await signedInAs(_owner);

    expect(await repository.writeSignedInUsersMissing(), [_owner]);
    await repository.updateAssetsV2([_cameraPhoto()]);

    expect((await db.select(db.remoteAssetEntity).getSingle()).ownerId, _owner);
    final user = await db.select(db.userEntity).getSingle();
    expect(user.id, _owner);
    expect(user.name, 'Main');
    expect(user.email, 'main@example.org');
    expect(user.avatarColor, AvatarColor.green);
    expect(user.hasProfileImage, isTrue);
    expect(user.profileChangedAt, DateTime.utc(2025, 1, 2));
  });

  test('a user already there is left as the server sent it', () async {
    await signedInAs(_owner, name: 'From the sign in');
    await db.into(db.userEntity).insert(UserEntityCompanion.insert(id: _owner, name: 'From the server', email: 's@x'));

    expect(await repository.writeSignedInUsersMissing(), isEmpty);
    expect((await db.select(db.userEntity).getSingle()).name, 'From the server');
  });

  test('nobody signed in: nothing written', () async {
    expect(await repository.writeSignedInUsersMissing(), isEmpty);
    expect(await db.select(db.userEntity).get(), isEmpty);
  });

  test('hasNoUsers: true on an empty database, false once a user is there, the signed-in account aside', () async {
    expect(await repository.hasNoUsers(), isTrue);
    await signedInAs(_owner);
    expect(await repository.hasNoUsers(), isTrue, reason: 'auth_user_entity is not user_entity');
    await db.into(db.userEntity).insert(UserEntityCompanion.insert(id: 'other', name: 'Other', email: 'o@example.org'));
    expect(await repository.hasNoUsers(), isFalse);
  });

  test('lacksSignedInUser: true while the signed-in account is not among the users, other users aside', () async {
    expect(await repository.lacksSignedInUser(), isFalse, reason: 'nobody signed in');
    await signedInAs(_owner);
    expect(await repository.lacksSignedInUser(), isTrue, reason: 'auth_user_entity is not user_entity');
    await db.into(db.userEntity).insert(UserEntityCompanion.insert(id: 'other', name: 'Other', email: 'o@example.org'));
    expect(await repository.lacksSignedInUser(), isTrue, reason: 'another user of the server, not the account');
    await db.into(db.userEntity).insert(UserEntityCompanion.insert(id: _owner, name: 'Owner', email: 'w@example.org'));
    expect(await repository.lacksSignedInUser(), isFalse);
  });
}
