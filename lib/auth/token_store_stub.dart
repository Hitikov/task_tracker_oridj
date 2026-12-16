import 'token_store.dart';

TokenStore createWebLocalStorageTokenStore() =>
    throw UnimplementedError('localStorage is only available on the web');
