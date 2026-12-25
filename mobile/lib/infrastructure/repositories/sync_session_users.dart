// The users of the app's database around a remote sync (issue 32). A photo of the account is written only when its
// owner is in user_entity (the one foreign key of remote_asset_entity), and only the server's stream fills that table:
// a sign in or a restored account writes the signed-in user into auth_user_entity alone, which no foreign key uses.

import 'package:drift/drift.dart';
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
}
