import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:nexo/core/config.dart';

class UpdateIntegrity {
  static String? digest(String? value) {
    if (value == null) return null;
    final raw = value.startsWith('sha256:') ? value.substring(7) : value;
    return RegExp(r'^[a-fA-F0-9]{64}$').hasMatch(raw)
        ? raw.toLowerCase()
        : null;
  }

  static String? cdnFolderFor(String name) {
    final n = name.toLowerCase();
    if (n.endsWith('.apk')) return 'apk';
    if (n.endsWith('.exe') || n.endsWith('-windows-x64.zip')) return 'windows';
    if (n.endsWith('-macos.zip')) return 'macos';
    if (n.endsWith('.tar.gz')) return 'linux';
    return null;
  }

  static String githubReleaseUrl(String tag, String name) =>
      'https://github.com/${UpdateConfig.repo}/releases/download/$tag/$name';

  static bool releaseAsset(String url, String tag, String name) {
    final uri = Uri.tryParse(url);
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment) {
      return false;
    }
    final path = uri.path.toLowerCase();
    if (uri.host == 'github.com') {
      return path ==
          '/${UpdateConfig.repo}/releases/download/$tag/$name'.toLowerCase();
    }
    if (uri.host == UpdateConfig.cdnHost) {
      final folder = cdnFolderFor(name);
      if (folder == null) return false;
      return path ==
          '${UpdateConfig.cdnPrefix}/$tag/$folder/$name'.toLowerCase();
    }
    return false;
  }

  static Future<bool> verify(File file, String? expected, int? size) async {
    final hash = digest(expected);
    if (hash == null || !await file.exists()) return false;
    if (size != null && await file.length() != size) return false;
    return (await sha256.bind(file.openRead()).first).toString() == hash;
  }
}
