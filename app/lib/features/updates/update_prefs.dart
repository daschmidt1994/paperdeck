import 'package:shared_preferences/shared_preferences.dart';

import 'release_info.dart';

/// Version string whose banner the user dismissed.
const updateDismissedKey = 'updatesDismissed';

/// Version string the user was already told about by a notification (or saw on the update screen).
const updateNotifiedKey = 'updatesNotified';

bool updateAlreadyHandled(SharedPreferences prefs, Version release) =>
    prefs.getString(updateNotifiedKey) == '$release' || prefs.getString(updateDismissedKey) == '$release';
