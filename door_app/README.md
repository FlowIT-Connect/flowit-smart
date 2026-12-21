# Solea Door - appli mobile (Flutter)

Appli séparée de Solea, sur le **même projet Supabase** et avec **le même compte** utilisateur.
Elle ouvre les portes en Bluetooth et relaie la liste et l'historique entre la porte et le serveur.

## Écrans

- **Connexion** (même compte que Solea), en français, anglais ou arabe.
- **Mes portes** : un bouton « Ouvrir » par porte. Fonctionne sans Internet, avec une clé valable 7 jours et renouvelée automatiquement.
- **Gérer la porte** (propriétaire, administrateur) :
  - **Clés** : donner une clé à un membre de la résidence, avec ou sans date de fin, ou la retirer.
  - **Badges** : ajouter un badge NTAG 424 DNA neuf devant le lecteur, ou le retirer.
  - **Historique** : passages, refus, badges copiés détectés.
  - **Menu** : mettre à jour la porte, installer le lecteur, réinitialiser.
- **Ajouter une porte** : création, puis installation du lecteur neuf en Bluetooth.

Les résidents sont les membres de la résidence (maison) dans Solea : on les invite depuis Solea.

## Première compilation

Le dossier contient le code (`lib/`), sans les dossiers Android et iOS. Pour les générer :

```
cd door_app
flutter create --project-name solea_door --org com.flowit --platforms android,ios .
flutter pub get
```

### Android : `android/app/src/main/AndroidManifest.xml`

Avant `<application …>` :

```xml
<uses-permission android:name="android.permission.INTERNET" />
<uses-permission android:name="android.permission.BLUETOOTH_SCAN" android:usesPermissionFlags="neverForLocation" />
<uses-permission android:name="android.permission.BLUETOOTH_CONNECT" />
<uses-permission android:name="android.permission.BLUETOOTH" android:maxSdkVersion="30" />
<uses-permission android:name="android.permission.BLUETOOTH_ADMIN" android:maxSdkVersion="30" />
<uses-permission android:name="android.permission.ACCESS_FINE_LOCATION" android:maxSdkVersion="30" />
```

Dans l'`<activity …>` principale (retour des liens reçus par e-mail) :

```xml
<intent-filter>
  <action android:name="android.intent.action.VIEW" />
  <category android:name="android.intent.category.DEFAULT" />
  <category android:name="android.intent.category.BROWSABLE" />
  <data android:scheme="soleadoor" android:host="auth-callback" />
</intent-filter>
```

Dans `android/app/build.gradle(.kts)` : `minSdk = 21` au minimum.

### iOS : `ios/Runner/Info.plist`

```xml
<key>NSBluetoothAlwaysUsageDescription</key>
<string>Solea Door utilise le Bluetooth pour ouvrir vos portes.</string>
<key>CFBundleURLTypes</key>
<array><dict><key>CFBundleURLSchemes</key><array><string>soleadoor</string></array></dict></array>
```

### Supabase

1. Appliquer la migration `supabase/migrations/20261221000000_solea_door.sql` sur le projet Solea.
2. Authentication > URL Configuration > Redirect URLs : ajouter `soleadoor://auth-callback`.

## Lancer

```
flutter run
```

Par défaut, l'appli utilise le projet Supabase de Solea (`lib/core/config.dart`).
