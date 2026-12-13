import 'package:firebase_core/firebase_core.dart' show FirebaseOptions;
import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, kIsWeb, TargetPlatform;

/// Default [FirebaseOptions] for use with your Firebase apps.
class DefaultFirebaseOptions {
  static FirebaseOptions get currentPlatform {
    if (kIsWeb) {
      return web;
    }
    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        return android;
      case TargetPlatform.iOS:
        return ios;
      case TargetPlatform.macOS:
        return macos;
      case TargetPlatform.windows:
        return windows;
      case TargetPlatform.linux:
        throw UnsupportedError(
          'DefaultFirebaseOptions have not been configured for linux - '
          'you can reconfigure this by running the FlutterFire CLI again.',
        );
      default:
        throw UnsupportedError(
          'DefaultFirebaseOptions are not supported for this platform.',
        );
    }
  }

  static const FirebaseOptions web = FirebaseOptions(
    apiKey: 'AIzaSyAYgugXS6qg69jlqt0PKE7liVDflqo5ehU',
    appId: '1:446572633895:web:6e900e3e13d80513a99302',
    messagingSenderId: '446572633895',
    projectId: 'love-plus-8b84d',
    authDomain: 'love-plus-8b84d.firebaseapp.com',
    storageBucket: 'love-plus-8b84d.firebasestorage.app',
  );

  static const FirebaseOptions android = FirebaseOptions(
    apiKey: 'AIzaSyDAA2sSwxKFTFXfo3p1it95xcrcpehiebg',
    appId: '1:446572633895:android:8a346ed5574979daa99302',
    messagingSenderId: '446572633895',
    projectId: 'love-plus-8b84d',
    storageBucket: 'love-plus-8b84d.firebasestorage.app',
  );

  static const FirebaseOptions ios = FirebaseOptions(
    apiKey: 'AIzaSyDXmeQqEcxQZY7M5DY1SNahmUeWzjoXFCg',
    appId: '1:446572633895:ios:1edaef31b53ac84da99302',
    messagingSenderId: '446572633895',
    projectId: 'love-plus-8b84d',
    storageBucket: 'love-plus-8b84d.firebasestorage.app',
    iosClientId: '446572633895-tbmqo8vpaeqom3plf3ljvd3b1jdn9pfi.apps.googleusercontent.com',
    iosBundleId: 'com.agam.loveplus',
  );

  static const FirebaseOptions macos = FirebaseOptions(
    apiKey: 'AIzaSyDXmeQqEcxQZY7M5DY1SNahmUeWzjoXFCg',
    appId: '1:446572633895:ios:1edaef31b53ac84da99302',
    messagingSenderId: '446572633895',
    projectId: 'love-plus-8b84d',
    storageBucket: 'love-plus-8b84d.firebasestorage.app',
    iosClientId: '446572633895-tbmqo8vpaeqom3plf3ljvd3b1jdn9pfi.apps.googleusercontent.com',
    iosBundleId: 'com.agam.loveplus',
  );

  static const FirebaseOptions windows = FirebaseOptions(
    apiKey: 'AIzaSyAYgugXS6qg69jlqt0PKE7liVDflqo5ehU',
    appId: '1:446572633895:web:6e900e3e13d80513a99302',
    messagingSenderId: '446572633895',
    projectId: 'love-plus-8b84d',
    authDomain: 'love-plus-8b84d.firebaseapp.com',
    storageBucket: 'love-plus-8b84d.firebasestorage.app',
  );
}
