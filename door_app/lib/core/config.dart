/// Configuration fournie à la compilation (même projet Supabase que Solea) :
///   flutter run --dart-define=SUPABASE_URL=https://xxx.supabase.co --dart-define=SUPABASE_KEY=CLE_PUBLIQUE
class AppConfig {
  static const supabaseUrl = String.fromEnvironment(
    'SUPABASE_URL',
    defaultValue: 'https://qhzlmzfdbajulnymrwvg.supabase.co',
  );

  /// Clé publique (anon / publishable) uniquement — jamais la clé service_role.
  static const supabaseKey = String.fromEnvironment(
    'SUPABASE_KEY',
    defaultValue: 'sb_publishable_is45UbEkZS6diyGIF0iCxQ_-gqZt0id',
  );

  /// Retour des liens reçus par e-mail (mot de passe oublié, confirmation d'inscription).
  /// À ajouter dans Supabase > Authentication > URL Configuration > Redirect URLs.
  static const authRedirectMobile = 'soleadoor://auth-callback';
}
