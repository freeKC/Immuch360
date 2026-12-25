// The users of the app's database around a remote sync (issue 32). A photo of the account is written only when its
// owner is in user_entity (the one foreign key of remote_asset_entity), and only the server's stream fills that table:
// a sign in or a restored account writes the signed-in user into auth_user_entity alone, which no foreign key uses.

import 'package:drift/drift.dart';
import 'package:immich_mobile/data/db/main/table/user/user.drift.dart';
import 'package:immich_mobile/infrastructure/repositories/sync_stream.repository.dart';

extension SyncSessionUsers on SyncStreamRepository {
  /// Whether the database holds no user of the server: an install that never synced, an account restored from a
  /// settings file, or a database emptied by a sign out
  Future<bool> hasNoUsers() async {
    final db = attachedDatabase;
    final query = db.selectOnly(db.userEntity)
      ..addColumns([db.userEntity.id])
      ..limit(1);
    return await query.getSingleOrNull() == null;
  }

  /// Whether a signed-in account is missing from the users although others may be there: the row of another user
  /// written by a sync that then stopped at the account's first photo (releases 47 to 61 on a restored session)
  Future<bool> lacksSignedInUser() async {
    final db = attachedDatabase;
    final missing = db.selectOnly(db.authUserEntity)
      ..addColumns([db.authUserEntity.id])
      ..where(notExistsQuery(db.select(db.userEntity)..where((user) => user.id.equalsExp(db.authUserEntity.id))))
      ..limit(1);
    return await missing.getSingleOrNull() != null;
  }

  /// Writes the signed-in account as a user when user_entity does not have it, from what the sign in loaded, so that
  /// the account's own photos have their owner. The server's own row replaces it when the stream brings it (an upsert
  /// of every column). Gives the ids written
  Future<List<String>> writeSignedInUsersMissing() {
    final db = attachedDatabase;
    return db.transaction(() async {
      final written = <String>[];
      for (final user in await db.select(db.authUserEntity).get()) {
        final known = db.selectOnly(db.userEntity)
          ..addColumns([db.userEntity.id])
          ..where(db.userEntity.id.equals(user.id));
        if (await known.getSingleOrNull() != null) {
          continue;
        }
        await db
            .into(db.userEntity)
            .insert(
              UserEntityCompanion.insert(
                id: user.id,
                name: user.name,
                email: user.email,
                hasProfileImage: Value(user.hasProfileImage),
                profileChangedAt: Value(user.profileChangedAt),
                avatarColor: Value(user.avatarColor),
              ),
              mode: InsertMode.insertOrIgnore,
            );
        written.add(user.id);
      }
      return written;
    });
  }
}
