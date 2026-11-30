// ignore_for_file: deprecated_member_use, avoid_web_libraries_in_flutter
// dart:html is used deliberately: this project targets web only (see
// api_key_service.dart for the same reasoning).
import 'dart:convert';
import 'dart:html' as html;
import 'package:http/http.dart' as http;
import 'conversation_log_service.dart';
import 'sync_chunker.dart';
import 'user_profile_service.dart';

/// Syncs the conversation log and profile through Firestore's REST API,
/// using Firebase email/password sign-in. The cloud document is named after
/// the signed-in user's UID, and the Firestore security rules must restrict
/// it to that UID -- the rules, not this code, are what protect the data.
///
/// Firestore caps each record at about 1 MB, so the history is split:
///   sync_conversation_log/{uid}              profile and version stamp
///   sync_conversation_log/{uid}/chunks/{id}  chat history (see sync_chunker)
/// All changes are saved in one commit: either every record is written or
/// none is. The rules must cover the chunks subcollection too.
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

  static const _api = 'https://firestore.googleapis.com/v1';
  static const _database = 'projects/$_projectId/databases/(default)/documents';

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
        final name = '$_database/sync_conversation_log/$uid';

        // The main record is read first. Every upload rewrites it, so if
        // another device saves after this point, our commit is rejected.
        final got = await _authorized((h) => http.get(Uri.parse('$_api/$name'), headers: h));
        Map<String, dynamic>? main;
        if (got.statusCode == 200) {
          main = jsonDecode(got.body) as Map<String, dynamic>;
        } else if (got.statusCode != 404) {
          // 404 just means nothing has been uploaded yet.
          lastError = 'Download failed (HTTP ${got.statusCode}): ${_errorCode(got.body)}';
          return false;
        }
        final remoteChunks = await _downloadChunks(name);
        if (remoteChunks == null) return false;

        String? field(String key) => main?['fields']?[key]?['stringValue'] as String?;
        // 'data' is the old single-record history. It is merged here and
        // dropped by the same commit that saves the split copy.
        final legacy = field('data');
        final remoteEntries = <ConversationEntry>[
          for (final json in [if (legacy != null) legacy, ...remoteChunks.values])
            for (final e in jsonDecode(json) as List<dynamic>)
              ConversationEntry.fromJson(e as Map<String, dynamic>),
        ];
        if (remoteEntries.isNotEmpty) await log.mergeWithRemote(remoteEntries);
        final profile = field('profile');
        if (profile != null) {
          final changes = field('profileChanges');
          await profiles.mergeWithRemote(
            UserProfile.fromJson(jsonDecode(profile) as Map<String, dynamic>),
            changes == null ? <String, dynamic>{} : jsonDecode(changes) as Map<String, dynamic>,
          );
        }

        final chunks = splitIntoChunks([for (final e in await log.readAll()) e.toJson()]);
        final writes = <Map<String, dynamic>>[
          // Only new or changed records are uploaded.
          for (final chunk in chunks.entries)
            if (remoteChunks[chunk.key] != chunk.value)
              {
                'update': {
                  'name': '$name/chunks/${chunk.key}',
                  'fields': {
                    'data': {'stringValue': chunk.value},
                  },
                },
              },
          {
            'update': {
              'name': name,
              'fields': {
                'profile': {'stringValue': jsonEncode((await profiles.read()).toJson())},
                'profileChanges': {'stringValue': jsonEncode(profiles.readChanges())},
                'updatedAt': {'timestampValue': DateTime.now().toUtc().toIso8601String()},
              },
            },
            'currentDocument':
                main == null ? {'exists': false} : {'updateTime': main['updateTime']},
          },
        ];
        final body = jsonEncode({'writes': writes});
        final sent = await _authorized((h) => http.post(
              Uri.parse('$_api/$_database:commit'),
              headers: {...h, 'content-type': 'application/json'},
              body: body,
            ));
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

  /// All history records, by ID. Returns null (and sets [lastError]) if any
  /// page fails, so a partial download is never treated as complete.
  Future<Map<String, String>?> _downloadChunks(String name) async {
    final chunks = <String, String>{};
    String? pageToken;
    do {
      var url = '$_api/$name/chunks?pageSize=100';
      if (pageToken != null) url += '&pageToken=${Uri.encodeQueryComponent(pageToken)}';
      final resp = await _authorized((h) => http.get(Uri.parse(url), headers: h));
      if (resp.statusCode != 200) {
        lastError = 'Download failed (HTTP ${resp.statusCode}): ${_errorCode(resp.body)}';
        return null;
      }
      final page = jsonDecode(resp.body) as Map<String, dynamic>;
      for (final doc in page['documents'] as List<dynamic>? ?? const []) {
        final data = doc['fields']?['data']?['stringValue'] as String?;
        if (data != null) chunks[(doc['name'] as String).split('/').last] = data;
      }
      pageToken = page['nextPageToken'] as String?;
    } while (pageToken != null);
    return chunks;
  }
}
