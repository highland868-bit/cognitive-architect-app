// ignore_for_file: deprecated_member_use, avoid_web_libraries_in_flutter
// dart:html is used deliberately: this project targets web only (see
// api_key_service.dart for the same reasoning).
import 'dart:convert';
import 'dart:html' as html;
import 'package:http/http.dart' as http;
import 'conversation_log_service.dart';
import 'user_profile_service.dart';

/// The cloud copy. [updateTime] is Firestore's version stamp, used to avoid
/// overwriting a newer copy written by another device.
class SyncPullResult {
  final List<ConversationEntry> entries;
  final UserProfile profile;
  final Map<String, dynamic> profileChanges;
  final String updateTime;
  SyncPullResult({
    required this.entries,
    required this.profile,
    required this.profileChanges,
    required this.updateTime,
  });
}

/// Syncs the conversation log and profile through Firestore's REST API,
/// using Firebase email/password sign-in. The cloud document is named after
/// the signed-in user's UID, and the Firestore security rules must restrict
/// it to that UID -- the rules, not this code, are what protect the data.
///
/// Stays signed in: the refresh token is kept in this browser's
/// localStorage. The password is never stored.
class SyncService {
  // Firebase web config is meant to be public -- security lives in
  // Firestore rules, not in hiding this.
  static const _apiKey = 'AIzaSyDNq1Ppa59kEQ_IDD2B74lCbtoHQINnI1w';
  static const _projectId = 'self-counselling-cdf75';

  static const _idTokenKey = 'auth_id_token';
  static const _refreshTokenKey = 'auth_refresh_token';
  static const _uidKey = 'auth_uid';
  static const _emailKey = 'auth_email';

  // Left over from the old anonymous/passphrase sync.
  static const _obsoleteKeys = ['sync_passphrase', 'sync_id_token', 'sync_refresh_token'];

  SyncService() {
    for (final key in _obsoleteKeys) {
      html.window.localStorage.remove(key);
    }
  }

  static String? get email => html.window.localStorage[_emailKey];
  static String? get uid => html.window.localStorage[_uidKey];

  static bool get isSignedIn =>
      uid != null && html.window.localStorage[_refreshTokenKey] != null;

  /// The most recent failure, or null after a successful operation.
  String? lastError;

  // Shared by every instance so two syncs never run at the same time.
  static Future<void> _chain = Future.value();

  /// Returns null on success, otherwise a message to show the user.
  Future<String?> signIn(String email, String password) async {
    try {
      final resp = await http.post(
        Uri.parse('https://identitytoolkit.googleapis.com/v1/accounts:signInWithPassword?key=$_apiKey'),
        headers: {'content-type': 'application/json'},
        body: jsonEncode({'email': email, 'password': password, 'returnSecureToken': true}),
      );
      if (resp.statusCode != 200) {
        final code = _errorCode(resp.body);
        if (code.startsWith('TOO_MANY_ATTEMPTS')) {
          return 'Too many attempts. Wait a while, then try again.';
        }
        return 'Sign-in failed. Check your email and password. ($code)';
      }
      final data = jsonDecode(resp.body) as Map<String, dynamic>;
      html.window.localStorage[_idTokenKey] = data['idToken'] as String;
      html.window.localStorage[_refreshTokenKey] = data['refreshToken'] as String;
      html.window.localStorage[_uidKey] = data['localId'] as String;
      html.window.localStorage[_emailKey] = data['email'] as String;
      lastError = null;
      return null;
    } catch (e) {
      return 'Could not reach the sign-in service: $e';
    }
  }

  static void signOut() {
    for (final key in [_idTokenKey, _refreshTokenKey, _uidKey, _emailKey]) {
      html.window.localStorage.remove(key);
    }
  }

  static String _errorCode(String body) {
    try {
      return (jsonDecode(body)['error']['message'] as String?) ?? 'unknown error';
    } catch (_) {
      return 'unknown error';
    }
  }

  /// ID tokens expire after about an hour; this gets a new one. The user is
  /// signed out only if Firebase says the saved login is no longer valid --
  /// never for a network problem or a temporary server error.
  Future<String> _refreshAuth() async {
    final refreshToken = html.window.localStorage[_refreshTokenKey];
    if (refreshToken == null) throw Exception('Not signed in.');
    final resp = await http.post(
      Uri.parse('https://securetoken.googleapis.com/v1/token?key=$_apiKey'),
      headers: {'content-type': 'application/x-www-form-urlencoded'},
      body: 'grant_type=refresh_token&refresh_token=${Uri.encodeQueryComponent(refreshToken)}',
    );
    if (resp.statusCode != 200) {
      final code = _errorCode(resp.body);
      const dead = ['TOKEN_EXPIRED', 'USER_DISABLED', 'USER_NOT_FOUND', 'INVALID_REFRESH_TOKEN'];
      if (dead.any(code.startsWith)) {
        signOut();
        throw Exception('Please sign in again. ($code)');
      }
      throw Exception('Could not renew sign-in ($code). Try again later.');
    }
    final data = jsonDecode(resp.body) as Map<String, dynamic>;
    html.window.localStorage[_idTokenKey] = data['id_token'] as String;
    html.window.localStorage[_refreshTokenKey] = data['refresh_token'] as String;
    return data['id_token'] as String;
  }

  /// Runs a request with the current token, renewing it once if rejected.
  Future<http.Response> _authorized(
      Future<http.Response> Function(Map<String, String> headers) request) async {
    final token = html.window.localStorage[_idTokenKey] ?? await _refreshAuth();
    var resp = await request({'authorization': 'Bearer $token'});
    // Firestore can return 403, not only 401, for a stale token.
    if (resp.statusCode == 401 || resp.statusCode == 403) {
      final fresh = await _refreshAuth();
      resp = await request({'authorization': 'Bearer $fresh'});
    }
    return resp;
  }

  String get _docUrl =>
      'https://firestore.googleapis.com/v1/projects/$_projectId/databases/(default)/documents/sync_conversation_log/$uid';

  /// Download, merge, then upload. Returns true only if all of it worked;
  /// otherwise [lastError] says why.
  Future<bool> sync(ConversationLogService log, UserProfileService profiles) {
    final result = _chain.then((_) => _syncOnce(log, profiles));
    _chain = result.then((_) {});
    return result;
  }

  Future<bool> _syncOnce(ConversationLogService log, UserProfileService profiles) async {
    if (!isSignedIn) {
      lastError = 'Not signed in.';
      return false;
    }
    try {
      // Retried in case another device uploads between our download and upload.
      for (var attempt = 0; attempt < 3; attempt++) {
        final url = _docUrl;
        final got = await _authorized((h) => http.get(Uri.parse(url), headers: h));
        SyncPullResult? remote;
        if (got.statusCode == 200) {
          remote = _parse(got.body);
        } else if (got.statusCode != 404) {
          // 404 just means nothing has been uploaded yet.
          lastError = 'Download failed (HTTP ${got.statusCode}): ${_errorCode(got.body)}';
          return false;
        }
        if (remote != null) {
          await log.mergeWithRemote(remote.entries);
          await profiles.mergeWithRemote(remote.profile, remote.profileChanges);
        }

        final entries = await log.readAll();
        final body = jsonEncode({
          'fields': {
            'data': {'stringValue': jsonEncode(entries.map((e) => e.toJson()).toList())},
            'profile': {'stringValue': jsonEncode((await profiles.read()).toJson())},
            'profileChanges': {'stringValue': jsonEncode(profiles.readChanges())},
            'updatedAt': {'timestampValue': DateTime.now().toUtc().toIso8601String()},
          },
        });
        final precondition = remote == null
            ? 'currentDocument.exists=false'
            : 'currentDocument.updateTime=${Uri.encodeQueryComponent(remote.updateTime)}';
        final sent = await _authorized(
            (h) => http.patch(Uri.parse('$url?$precondition'), headers: h, body: body));
        if (sent.statusCode == 200) {
          lastError = null;
          return true;
        }
        lastError = 'Upload failed (HTTP ${sent.statusCode}): ${_errorCode(sent.body)}';
        // 400/409 can mean the cloud copy changed; download it again.
        if (sent.statusCode != 400 && sent.statusCode != 409) return false;
      }
      return false;
    } catch (e) {
      lastError = '$e';
      return false;
    }
  }

  SyncPullResult _parse(String body) {
    final doc = jsonDecode(body) as Map<String, dynamic>;
    String? field(String name) => doc['fields']?[name]?['stringValue'] as String?;
    final data = field('data');
    final profile = field('profile');
    final changes = field('profileChanges');
    return SyncPullResult(
      entries: data == null
          ? []
          : (jsonDecode(data) as List<dynamic>)
              .map((e) => ConversationEntry.fromJson(e as Map<String, dynamic>))
              .toList(),
      profile: profile == null
          ? UserProfile.empty()
          : UserProfile.fromJson(jsonDecode(profile) as Map<String, dynamic>),
      profileChanges:
          changes == null ? <String, dynamic>{} : jsonDecode(changes) as Map<String, dynamic>,
      updateTime: doc['updateTime'] as String,
    );
  }
}
