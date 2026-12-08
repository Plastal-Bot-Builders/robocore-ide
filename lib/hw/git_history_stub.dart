// The web app: no project folders, so no git; the history stays in the browser (PrefsHistory).
import '../state/history.dart';
import '../state/models.dart';
import '../state/project_folder.dart';

Future<HistoryStore?> gitHistoryFor(ProjectFolder? folder, Project p) async => null;
