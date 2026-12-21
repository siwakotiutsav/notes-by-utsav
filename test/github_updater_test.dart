import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:notes_by_utsav/features/updates/github_update_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('SemanticVersion parses and compares release tags accurately', () {
    expect(SemanticVersion.parse('v1.1.0') > SemanticVersion.parse('1.0.0'), isTrue);
    expect(SemanticVersion.parse('1.10.0') > SemanticVersion.parse('1.2.9'), isTrue);
    expect(SemanticVersion.parse('v1.1.0+2'), SemanticVersion.parse('1.1.0'));
    expect(SemanticVersion.parse('1.0.0') < SemanticVersion.parse('1.0.1'), isTrue);
  });

  test('GitHubUpdateService detects newer stable release and parses APK + SHA256 assets', () async {
    final mockClient = MockClient((req) async {
      expect(req.url.scheme, 'https');
      return http.Response(
        jsonEncode({
          'tag_name': 'v1.2.0',
          'name': 'Notes by Utsav v1.2.0',
          'body': '- Smoother zoom\n- Bug fixes',
          'draft': false,
          'prerelease': false,
          'html_url': 'https://github.com/siwakotiutsav/notes-by-utsav/releases/tag/v1.2.0',
          'assets': [
            {
              'name': 'notes-by-utsav-v1.2.0.apk',
              'size': 123456,
              'browser_download_url':
                  'https://github.com/siwakotiutsav/notes-by-utsav/releases/download/v1.2.0/notes-by-utsav-v1.2.0.apk',
            },
            {
              'name': 'notes-by-utsav-v1.2.0.apk.sha256',
              'size': 92,
              'browser_download_url':
                  'https://github.com/siwakotiutsav/notes-by-utsav/releases/download/v1.2.0/notes-by-utsav-v1.2.0.apk.sha256',
            },
          ],
        }),
        200,
      );
    });

    final svc = GitHubUpdateService(httpClient: mockClient);
    final res = await svc.checkForUpdates(
      overrideCurrentVersion: const SemanticVersion(1, 1, 0),
    );
    expect(res.hasUpdate, isTrue);
    expect(res.latestRelease, isNotNull);
    expect(res.latestRelease!.version, const SemanticVersion(1, 2, 0));
    expect(res.latestRelease!.apkAssetName, 'notes-by-utsav-v1.2.0.apk');
    expect(res.latestRelease!.sha256AssetUrl, isNotNull);
  });

  test('GitHubUpdateService flags private-repo 404 honestly without token', () async {
    final mockClient = MockClient((_) async => http.Response('Not Found', 404));
    final svc = GitHubUpdateService(httpClient: mockClient);
    final res = await svc.checkForUpdates(
      overrideCurrentVersion: const SemanticVersion(1, 1, 0),
    );
    expect(res.hasUpdate, isFalse);
    expect(res.requiresPrivateToken, isTrue);
  });

  test('downloadAndVerifyApk validates matching SHA-256 and rejects tampered payloads', () async {
    final apkPayload = Uint8List.fromList(utf8.encode('PK_SIMULATED_SIGNED_APK_BYTES_V1_2'));
    final validSha = sha256.convert(apkPayload).toString();
    final tempDir = await Directory.systemTemp.createTemp('nbu_upd_test_');

    // 1. Valid SHA-256 download succeeds
    final validClient = MockClient.streaming((req, _) async {
      if (req.url.toString().endsWith('.sha256')) {
        return http.StreamedResponse(
          Stream.value(utf8.encode('$validSha  notes-by-utsav-v1.2.0.apk\n')),
          200,
        );
      }
      return http.StreamedResponse(
        Stream.value(apkPayload),
        200,
        contentLength: apkPayload.length,
      );
    });

    const release = ReleaseInfo(
      tagName: 'v1.2.0',
      version: SemanticVersion(1, 2, 0),
      title: 'v1.2.0',
      releaseNotes: 'Test',
      htmlUrl: 'https://github.com/siwakotiutsav/notes-by-utsav/releases/tag/v1.2.0',
      apkDownloadUrl: 'https://github.com/siwakotiutsav/notes-by-utsav/releases/download/v1.2.0/notes-by-utsav-v1.2.0.apk',
      apkAssetName: 'notes-by-utsav-v1.2.0.apk',
      apkSizeBytes: 34,
      sha256AssetUrl: 'https://github.com/siwakotiutsav/notes-by-utsav/releases/download/v1.2.0/notes-by-utsav-v1.2.0.apk.sha256',
    );

    final svcOk = GitHubUpdateService(httpClient: validClient);
    final downloaded = await svcOk.downloadAndVerifyApk(
      release: release,
      onProgress: (_) {},
      customCacheDir: tempDir,
    );
    expect(downloaded.existsSync(), isTrue);
    expect(await downloaded.readAsBytes(), apkPayload);

    // 2. Tampered SHA-256 must throw and delete partial file
    final badClient = MockClient.streaming((req, _) async {
      if (req.url.toString().endsWith('.sha256')) {
        return http.StreamedResponse(
          Stream.value(utf8.encode('${'0' * 64}  notes-by-utsav-v1.2.0.apk\n')),
          200,
        );
      }
      return http.StreamedResponse(Stream.value(apkPayload), 200);
    });
    final svcBad = GitHubUpdateService(httpClient: badClient);
    await expectLater(
      svcBad.downloadAndVerifyApk(
        release: release,
        onProgress: (_) {},
        customCacheDir: tempDir,
      ),
      throwsStateError,
    );

    await tempDir.delete(recursive: true);
  });
}
