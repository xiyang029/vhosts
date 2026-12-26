import 'dart:convert';
import 'dart:io';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/widgets.dart';
import 'package:open_filex/open_filex.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../../app/app_theme.dart';

class _AppReleaseInfo {
  const _AppReleaseInfo({
    required this.version,
    required this.apkUrl,
    required this.fileName,
  });

  final String version;
  final String apkUrl;
  final String fileName;
}

class AppUpdateService {
  AppUpdateService._();

  static final AppUpdateService instance = AppUpdateService._();

  HttpClient? _httpClient;
  Future<void>? _activeCheck;
  String? _pendingInstallPath;

  HttpClient get _client => _httpClient ??= HttpClient();

  void dispose() {
    _httpClient?.close(force: true);
    _httpClient = null;
    _activeCheck = null;
    _pendingInstallPath = null;
  }

  Future<void> checkForUpdates(
    BuildContext context, {
    void Function(int received, int? total)? onDownloadProgress,
  }) {
    final active = _activeCheck;
    if (active != null) {
      return active;
    }

    final future =
        _checkForUpdates(
          context,
          onDownloadProgress: onDownloadProgress,
        ).whenComplete(() {
          _activeCheck = null;
        });
    _activeCheck = future;
    return future;
  }

  /// 用户从“安装未知应用”权限页返回后，自动继续安装之前下载好的 APK。
  Future<void> resumePendingInstall(BuildContext context) async {
    final apkPath = _pendingInstallPath;
    if (apkPath == null || !context.mounted) {
      return;
    }
    if (!await Permission.requestInstallPackages.isGranted) {
      return;
    }
    _pendingInstallPath = null;
    try {
      await _launchInstaller(apkPath);
    } catch (error) {
      if (context.mounted) {
        showVhostsToast(context, '安装失败：$error');
      }
    }
  }

  Future<void> _checkForUpdates(
    BuildContext context, {
    void Function(int received, int? total)? onDownloadProgress,
  }) async {
    if (!Platform.isAndroid) {
      return;
    }

    try {
      final currentVersion = (await PackageInfo.fromPlatform()).version.trim();
      if (currentVersion.isEmpty) {
        throw StateError('无法读取应用版本');
      }
      final release = await _fetchLatestRelease();
      if (!context.mounted ||
          !_isVersionNewer(release.version, currentVersion)) {
        return;
      }

      final shouldDownload =
          await showShadDialog<bool>(
            context: context,
            builder: (dialogContext) => ShadDialog.alert(
              title: const Text('发现新版本'),
              description: Text(
                '当前版本 $currentVersion，最新版本 ${release.version}。\n是否立即下载并安装 arm64-v8a APK？',
              ),
              actions: [
                ShadButton.outline(
                  onPressed: () => Navigator.of(dialogContext).pop(false),
                  child: const Text('稍后'),
                ),
                ShadButton(
                  onPressed: () => Navigator.of(dialogContext).pop(true),
                  child: const Text('下载'),
                ),
              ],
            ),
          ) ==
          true;

      if (!context.mounted || !shouldDownload) {
        return;
      }

      showVhostsToast(context, '开始后台下载更新，完成后将自动安装');
      final file = await _downloadReleaseApk(
        release,
        onDownloadProgress: onDownloadProgress,
      );
      if (!context.mounted) {
        return;
      }

      await _openDownloadedApk(file.path);
    } catch (error) {
      if (!context.mounted) {
        return;
      }
      showVhostsToast(context, '检查更新失败：$error');
    }
  }

  Future<_AppReleaseInfo> _fetchLatestRelease() async {
    if (!Platform.isAndroid) {
      throw UnsupportedError('Android only');
    }

    final response = await _get(_latestReleaseUri);
    final Map<String, dynamic> data =
        json.decode(await utf8.decodeStream(response)) as Map<String, dynamic>;
    final assets = data['assets'] as List<dynamic>? ?? const [];
    await _ensureArm64V8aSupported();
    final apkAsset = _selectApkAsset(assets);
    final releaseVersion = (data['tag_name'] as String?)?.trim();
    if (releaseVersion == null || releaseVersion.isEmpty) {
      throw const FormatException('Release tag_name is missing');
    }

    return _AppReleaseInfo(
      version: releaseVersion,
      apkUrl: apkAsset['browser_download_url'] as String,
      fileName: _buildLocalApkFileName(releaseVersion),
    );
  }

  Future<File> _downloadReleaseApk(
    _AppReleaseInfo release, {
    void Function(int received, int? total)? onDownloadProgress,
  }) async {
    final directory = await getTemporaryDirectory();
    final file = File(
      '${directory.path}${Platform.pathSeparator}${release.fileName}',
    );
    if (await file.exists()) {
      return file;
    }

    final temporaryFile = File('${file.path}.part');
    IOSink? sink;
    try {
      if (await temporaryFile.exists()) {
        await temporaryFile.delete();
      }
      final response = await _get(Uri.parse(release.apkUrl));
      final total = response.contentLength >= 0 ? response.contentLength : null;
      var received = 0;
      var lastReportAt = 0;
      sink = temporaryFile.openWrite();
      await for (final chunk in response) {
        sink.add(chunk);
        received += chunk.length;
        final now = DateTime.now().millisecondsSinceEpoch;
        if (now - lastReportAt >= 100) {
          lastReportAt = now;
          onDownloadProgress?.call(received, total);
        }
      }
      await sink.flush();
      await sink.close();
      sink = null;
      onDownloadProgress?.call(received, total);
      if (!await temporaryFile.exists() || await temporaryFile.length() == 0) {
        throw FileSystemException('下载完成但文件为空', temporaryFile.path);
      }
      await temporaryFile.rename(file.path);
      return file;
    } catch (_) {
      await sink?.close();
      if (await temporaryFile.exists()) {
        await temporaryFile.delete();
      }
      rethrow;
    }
  }

  Future<void> _openDownloadedApk(String apkPath) async {
    if (!await Permission.requestInstallPackages.isGranted) {
      _pendingInstallPath = apkPath;
      await Permission.requestInstallPackages.request();
      return;
    }

    _pendingInstallPath = null;
    await _launchInstaller(apkPath);
  }

  Future<void> _launchInstaller(String apkPath) async {
    final result = await OpenFilex.open(
      apkPath,
      type: 'application/vnd.android.package-archive',
    );

    switch (result.type) {
      case ResultType.done:
        break;
      case ResultType.permissionDenied:
        throw StateError('无法打开安装包，请检查文件访问权限');
      case ResultType.noAppToOpen:
        throw StateError('系统没有可用的安装程序');
      case ResultType.fileNotFound:
        throw StateError('安装包不存在，请重新下载');
      case ResultType.error:
        throw StateError('打开安装包失败：${result.message}');
    }
  }

  Future<HttpClientResponse> _get(Uri uri) async {
    final request = await _client.getUrl(uri);
    request.followRedirects = true;
    request.headers.set(HttpHeaders.userAgentHeader, 'vhosts-app-updater');
    request.headers.set(
      HttpHeaders.acceptHeader,
      'application/vnd.github+json',
    );
    final response = await request.close();
    if (response.statusCode >= 400) {
      throw HttpException(
        'Request failed with status ${response.statusCode}',
        uri: uri,
      );
    }
    return response;
  }

  Future<void> _ensureArm64V8aSupported() async {
    final supportedAbis = (await DeviceInfoPlugin().androidInfo).supportedAbis;
    if (supportedAbis.contains(_androidAbi)) {
      return;
    }

    if (supportedAbis.isEmpty) {
      throw StateError('无法识别当前设备 ABI');
    }

    throw StateError('当前设备不支持 $_androidAbi ABI');
  }

  Map<dynamic, dynamic> _selectApkAsset(List<dynamic> assets) {
    for (final asset in assets.whereType<Map>()) {
      if (asset['name'] == _releaseApkName) {
        return asset;
      }
    }

    throw FormatException('APK asset $_releaseApkName not found');
  }

  String _buildLocalApkFileName(String version) {
    final safeVersion = version.replaceAll(RegExp(r'[^0-9A-Za-z._-]'), '_');
    return 'vhosts-$safeVersion-$_androidAbi.apk';
  }

  bool _isVersionNewer(String latest, String current) {
    final latestParts = _versionParts(latest);
    final currentParts = _versionParts(current);
    final length = latestParts.length > currentParts.length
        ? latestParts.length
        : currentParts.length;
    for (var index = 0; index < length; index++) {
      final latestPart = index < latestParts.length ? latestParts[index] : 0;
      final currentPart = index < currentParts.length ? currentParts[index] : 0;
      if (latestPart != currentPart) {
        return latestPart > currentPart;
      }
    }
    return false;
  }

  List<int> _versionParts(String version) {
    return version
        .split(RegExp(r'[^0-9]+'))
        .where((part) => part.isNotEmpty)
        .map((part) => int.tryParse(part) ?? 0)
        .toList(growable: false);
  }

  static final Uri _latestReleaseUri = Uri.parse(
    'https://api.github.com/repos/xiyang029/vhosts/releases/latest',
  );
  static const String _androidAbi = 'arm64-v8a';
  static const String _releaseApkName = 'app-arm64-v8a-release.apk';
}
