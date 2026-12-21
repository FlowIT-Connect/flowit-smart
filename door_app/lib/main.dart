import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'core/config.dart';
import 'core/l10n.dart';
import 'core/theme.dart';
import 'data/app_state.dart';
import 'data/backend.dart';
import 'ui/auth_screen.dart';
import 'ui/home_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  LicenseRegistry.addLicense(() async* {
    for (final (font, file) in const [('Manrope', 'OFL-Manrope.txt'), ('IBM Plex Sans Arabic', 'OFL-IBMPlexSansArabic.txt')]) {
      yield LicenseEntryWithLineBreaks([font], await rootBundle.loadString('assets/fonts/$file'));
    }
  });
  await Supabase.initialize(url: AppConfig.supabaseUrl, publishableKey: AppConfig.supabaseKey);

  Locale? locale;
  try {
    final code = (await SharedPreferences.getInstance()).getString('locale');
    if (code != null) locale = Locale(code);
  } catch (_) {}
  locale ??= L10n.resolve(WidgetsBinding.instance.platformDispatcher.locale);

  runApp(SoleaDoorApp(state: AppState(Backend(Supabase.instance.client), locale)));
}

class SoleaDoorApp extends StatefulWidget {
  const SoleaDoorApp({super.key, required this.state});
  final AppState state;

  @override
  State<SoleaDoorApp> createState() => _SoleaDoorAppState();
}

class _SoleaDoorAppState extends State<SoleaDoorApp> {
  StreamSubscription<AuthState>? _auth;

  @override
  void initState() {
    super.initState();
    _auth = widget.state.backend.authChanges.listen((_) {
      setState(() {});
      widget.state.refresh();
    });
  }

  @override
  void dispose() {
    _auth?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AppScope(
      state: widget.state,
      child: ListenableBuilder(
        listenable: widget.state,
        builder: (context, _) => MaterialApp(
          title: 'Solea Door',
          debugShowCheckedModeBanner: false,
          theme: AppTheme.light(),
          darkTheme: AppTheme.dark(),
          locale: widget.state.locale,
          supportedLocales: L10n.supported,
          localizationsDelegates: const [
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          home: widget.state.signedIn ? const HomeScreen() : const AuthScreen(),
        ),
      ),
    );
  }
}
