/// Immuch360: the viewer of a photo or a video that another app handed over ("Open with") opens before any session,
/// above the welcome page: the file needs no server and is no file of the library, and asking for a server first would
/// stand between the user and the file. The Android view intent handler lets that one route through the AuthGuard by
/// its arguments, the very object of the route it builds; any other route still needs a session.
abstract final class OutsideFilePass {
  static Object? _args;

  /// Lets the route whose arguments are [args] through, until [clear]
  static void allow(Object? args) => _args = args;

  static void clear() => _args = null;

  /// Whether the route of [args] is the one let through
  static bool allows(Object? args) => args != null && identical(args, _args);
}
