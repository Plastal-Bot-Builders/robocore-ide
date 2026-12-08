// Project history as git in each project's folder (the desktop apps' projects folder). The web app keeps the
// history in the browser instead (lib/state/history.dart); there this answers null.
export 'git_history_stub.dart' if (dart.library.io) 'git_history_native.dart';
