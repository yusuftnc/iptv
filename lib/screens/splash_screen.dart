import 'dart:async';

import 'package:flutter/material.dart';
import '../models/saved_playlist.dart';
import '../services/app_settings.dart';
import '../services/cloud_sync_service.dart';
import '../services/iptv_service.dart';
import '../services/m3u_parser.dart';
import '../services/playlist_content.dart';
import '../services/storage_service.dart';
import '../widgets/brand_loading_curtain.dart';
import 'home_screen.dart';
import 'm3u_list_screen.dart';
import 'player_screen.dart';
import 'source_screen.dart';

class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen> {
  @override
  void initState() {
    super.initState();
    _checkLoginStatus();
  }

  Future<void> _checkLoginStatus() async {
    await Future.delayed(const Duration(seconds: 2));

    if (!mounted) return;

    final storage = StorageService();
    SavedPlaylist? active;
    try {
      final playlists = await storage.getPlaylists();
      final activeId = await storage.getActivePlaylistId();
      for (final playlist in playlists) {
        if (playlist.id == activeId) {
          active = playlist;
          break;
        }
      }
    } catch (_) {
      active = null;
    }
    if (!mounted) return;

    if (active != null && active.isXtream) {
      final opened = await _openXtream(active);
      if (!mounted) return;
      if (opened) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            AppText.get('loginFailedNamed').replaceAll('{name}', active.name),
          ),
        ),
      );
    } else if (active != null) {
      final opened = await _openM3u(active);
      if (!mounted) return;
      if (opened) return;
    }

    _go(const SourceScreen());
  }

  Future<bool> _openXtream(SavedPlaylist playlist) async {
    final iptv = IptvService();
    await iptv.initialize(
      host: playlist.host,
      port: playlist.port,
      username: playlist.username,
      password: playlist.password,
    );
    bool ok;
    var reachable = true;
    try {
      ok = await iptv.login(timeout: const Duration(seconds: 15));
    } catch (_) {
      ok = false;
      reachable = false;
    }
    if (!mounted) return false;
    if (!ok) {
      if (reachable || !await iptv.hasOfflineCatalog() || !mounted) {
        return false;
      }
      iptv.useOfflineSession();
      unawaited(CloudSyncService.instance.start(
        host: playlist.host,
        port: playlist.port,
        username: playlist.username,
        password: playlist.password,
      ));
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            AppText.get('offlineCatalog').replaceAll('{name}', playlist.name),
          ),
        ),
      );
      _go(const HomeScreen());
      return true;
    }
    await CloudSyncService.instance.start(
      host: playlist.host,
      port: playlist.port,
      username: playlist.username,
      password: playlist.password,
    );
    if (!mounted) return false;
    _go(const HomeScreen());
    return true;
  }

  Future<bool> _openM3u(SavedPlaylist playlist) async {
    try {
      final parsed = await PlaylistContent.load(playlist);
      if (!mounted || !parsed.isValid) return false;
      if (parsed.isHls) {
        final uri = playlist.m3uPath.isNotEmpty
            ? Uri.file(playlist.m3uPath).toString()
            : playlist.m3uUrl;
        _go(PlayerScreen(
          contentId: playlist.id,
          streamUrl: uri,
          contentType: 'live',
          name: playlist.name,
          historyId: playlist.id,
        ));
        return true;
      }
      _go(M3uListScreen(
        title: playlist.name,
        entries: parsed.entries,
        backToSources: true,
      ));
      return true;
    } catch (_) {
      return false;
    }
  }

  void _go(Widget page) {
    Navigator.pushReplacement(
      context,
      PageRouteBuilder(
        pageBuilder: (context, animation, secondaryAnimation) => page,
        transitionsBuilder: (context, animation, secondaryAnimation, child) {
          return FadeTransition(opacity: animation, child: child);
        },
        transitionDuration: const Duration(milliseconds: 100),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      body: BrandLoadingCurtain(opaque: true),
    );
  }
}
