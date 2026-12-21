import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/protocol.dart';
import 'backend.dart';

class AppState extends ChangeNotifier {
  AppState(this.backend, this.locale);

  final Backend backend;
  Locale locale;
  List<DoorKey> keys = [];
  List<HomeRef> homes = [];
  bool online = true;
  bool loading = false;

  bool get signedIn => backend.userId != null;
  List<HomeRef> get managedHomes => homes.where((h) => h.isManager).toList();

  bool managesHome(String homeId) => homes.any((h) => h.id == homeId && h.isManager);

  DoorKey? keyFor(String doorId) {
    for (final k in keys) {
      if (k.doorId == doorId) return k;
    }
    return null;
  }

  Future<void> setLocale(Locale l) async {
    locale = l;
    notifyListeners();
    try {
      (await SharedPreferences.getInstance()).setString('locale', l.languageCode);
    } catch (_) {}
  }

  Future<void> refresh() async {
    if (!signedIn) return;
    loading = true;
    notifyListeners();
    final (k, isOnline) = await backend.myKeys();
    keys = k;
    online = isOnline;
    if (isOnline) {
      try {
        homes = await backend.myHomes();
      } catch (_) {}
    }
    loading = false;
    notifyListeners();
  }

  void clear() {
    keys = [];
    homes = [];
    notifyListeners();
  }
}

class AppScope extends InheritedNotifier<AppState> {
  const AppScope({super.key, required AppState state, required super.child}) : super(notifier: state);

  static AppState of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<AppScope>()!.notifier!;

  static AppState read(BuildContext context) => context.getInheritedWidgetOfExactType<AppScope>()!.notifier!;
}
