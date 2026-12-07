import 'dart:async';

import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:flutter/services.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:sutu_player/utils/logger.dart';
import '../models/content_item.dart';
import '../models/live_channel.dart';
import '../services/app_settings.dart';
import '../services/iptv_service.dart';
import '../services/cloud_sync_service.dart';
import '../services/storage_service.dart';
import 'source_screen.dart';
import 'player_screen.dart';
import 'series_detail_screen.dart';
import 'search_screen.dart';
import 'favorites_screen.dart';
import 'watch_history_screen.dart';
import 'paywall_screen.dart';
import 'support_screen.dart';
import '../widgets/app_loading_gate.dart';
import '../widgets/banner_ad_slot.dart';
import '../widgets/brand_loading_curtain.dart';
import 'movie_details_screen.dart';
import '../models/watch_history.dart';
import '../services/database_service.dart';
import '../services/purchase_service.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  final IptvService _iptvService = IptvService();
  int _currentIndex = 0;
  bool _isLoading = true;
  String _errorMessage = '';

  // Kategoriler ve içerikler
  List<Map<String, dynamic>> _liveCategories = [];
  List<Map<String, dynamic>> _movieCategories = [];
  List<Map<String, dynamic>> _seriesCategories = [];

  // Seçilen kategori içerikleri
  List<Map<String, dynamic>> _selectedCategoryContent = [];
  String _selectedCategoryName = '';
  String _selectedCategoryId = '';
  String _currentContentType = 'live'; // 'live', 'movie', 'series'

  List<Map<String, dynamic>> _latestMovies = [];
  List<Map<String, dynamic>> _latestSeries = [];
  List<Map<String, dynamic>> _latestChannels = [];
  List<WatchHistory> _lastWatchedMovies = [];
  List<WatchHistory> _lastWatchedSeries = [];
  int _loadSeq = 0;
  int _proSwipeCount = 0;
  double _proSwipeDx = 0;
  DateTime? _proSwipeLastAt;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    CloudSyncService.instance.revision.addListener(_onCloudRevision);
    _loadContent();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    CloudSyncService.instance.revision.removeListener(_onCloudRevision);
    super.dispose();
  }

  void _onProSwipeEnd(DragEndDetails details) {
    final dx = _proSwipeDx;
    _proSwipeDx = 0;
    final now = DateTime.now();
    final last = _proSwipeLastAt;
    // Sağdan sola veya kısa kaydırma sayacı sıfırlar; aralar 2 sn'yi geçmesin.
    if (dx < 60 || (details.primaryVelocity ?? 0) < 0) {
      _proSwipeCount = 0;
      _proSwipeLastAt = null;
      return;
    }
    if (last == null || now.difference(last) > const Duration(seconds: 2)) {
      _proSwipeCount = 0;
    }
    _proSwipeCount++;
    _proSwipeLastAt = now;
    if (_proSwipeCount < 3) return;
    _proSwipeCount = 0;
    _proSwipeLastAt = null;
    PurchaseService.instance.unlockEverythingLocally();
    HapticFeedback.mediumImpact();
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Pro açıldı')),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _reloadContinueWatching(fromCloud: true);
    }
  }

  void _onCloudRevision() {
    _reloadContinueWatching();
  }

  Future<void> _reloadContinueWatching({bool fromCloud = false}) async {
    if (!mounted || _currentIndex != 0) return;
    final db = DatabaseService();
    final movies = await db.getLastWatched(
      'movie',
      limit: 10,
      refreshFromCloud: fromCloud,
    );
    final series = await db.getLastWatched(
      'series',
      limit: 10,
      refreshFromCloud: fromCloud,
    );
    if (!mounted) return;
    setState(() {
      _lastWatchedMovies = movies;
      _lastWatchedSeries = series;
    });
  }

  bool _tabHasContent(int index) {
    switch (index) {
      case 0:
        return _latestMovies.isNotEmpty ||
            _latestSeries.isNotEmpty ||
            _latestChannels.isNotEmpty ||
            _lastWatchedMovies.isNotEmpty ||
            _lastWatchedSeries.isNotEmpty;
      case 1:
        return _liveCategories.isNotEmpty;
      case 2:
        return _movieCategories.isNotEmpty;
      case 3:
        return _seriesCategories.isNotEmpty;
      default:
        return false;
    }
  }

  Future<void> _loadContent() async {
    final index = _currentIndex;
    final seq = ++_loadSeq;
    final showSpinner = !_tabHasContent(index);
    try {
      if (showSpinner) {
        setState(() {
          _isLoading = true;
          _errorMessage = '';
        });
      } else if (_isLoading || _errorMessage.isNotEmpty) {
        setState(() {
          _isLoading = false;
          _errorMessage = '';
        });
      }

      // Tek perde: sıralı katalog + parse + sort bitene kadar.
      await AppLoadingGate.whileBusy(() async {
        switch (index) {
          case 0: // Yeniler
            _latestMovies = await _iptvService.getLatestMovies(limit: 30);
            _latestSeries = await _iptvService.getLatestSeries(limit: 30);
            _latestChannels = await _iptvService.getLatestChannels(limit: 10);
            final db = DatabaseService();
            _lastWatchedMovies = await db.getLastWatched('movie', limit: 10);
            _lastWatchedSeries = await db.getLastWatched('series', limit: 10);
            unawaited(_reloadContinueWatching(fromCloud: true));
            break;
          case 1: // TV Kanalları
            _currentContentType = 'live';
            final categories = await _iptvService.getLiveCategories();
            _liveCategories = categories;
            break;
          case 2: // Filmler
            _currentContentType = 'movie';
            final categories = await _iptvService.getMovieCategories();
            _movieCategories = categories;
            break;
          case 3: // Diziler
            _currentContentType = 'series';
            final categories = await _iptvService.getSeriesCategories();
            _seriesCategories = categories;
            break;
        }
      });

      if (!mounted || seq != _loadSeq) return;
      setState(() {
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted || seq != _loadSeq) return;
      setState(() {
        _errorMessage = 'İçerik yüklenirken hata oluştu: ${e.toString()}';
        _isLoading = false;
      });
    }
  }

  List<Map<String, dynamic>>? _cachedCategory(
    String categoryId,
    String categoryType,
  ) {
    switch (categoryType) {
      case 'live':
        final channels = _iptvService.freshChannels(categoryId);
        if (channels == null) return null;
        return List<Map<String, dynamic>>.from(channels);
      case 'movie':
        final movies = _iptvService.freshMovies();
        if (movies == null) return null;
        return movies
            .where((movie) => movie['category_id']?.toString() == categoryId)
            .toList();
      case 'series':
        final series = _iptvService.freshSeries();
        if (series == null) return null;
        return series
            .where((serie) => serie['category_id']?.toString() == categoryId)
            .toList();
      default:
        return null;
    }
  }

  Future<void> _loadCategoryContent(
      String categoryId, String categoryType) async {
    final cached = _cachedCategory(categoryId, categoryType);
    if (cached != null) {
      if (!mounted) return;
      setState(() {
        _selectedCategoryContent = cached;
        _isLoading = false;
        _errorMessage = '';
      });
      return;
    }

    try {
      setState(() {
        _isLoading = true;
        _errorMessage = '';
      });

      List<Map<String, dynamic>> content = [];

      switch (categoryType) {
        case 'live':
          content = List<Map<String, dynamic>>.from(
            await _iptvService.getChannels(categoryId),
          );
          break;
        case 'movie':
          final allMovies = await _iptvService.getMovies();
          content = allMovies
              .where((movie) => movie['category_id']?.toString() == categoryId)
              .toList();
          break;
        case 'series':
          final allSeries = await _iptvService.getSeries();
          content = allSeries
              .where((serie) => serie['category_id']?.toString() == categoryId)
              .toList();
          break;
      }
      Log.d("DBG",
          'Debug - Loaded content for category $categoryId: ${content.length} items');

      if (mounted) {
        setState(() {
          _selectedCategoryContent = content;
          _isLoading = false;
        });
      }
    } catch (e) {
      Log.d("DBG", 'Debug - Error loading category content: $e');
      if (mounted) {
        setState(() {
          _errorMessage = 'İçerik yüklenirken bir hata oluştu: ${e.toString()}';
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _logout() async {
    await CloudSyncService.instance.stop();
    final storageService = StorageService();
    await storageService.clearActivePlaylist();

    if (mounted) {
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(builder: (context) => const SourceScreen()),
      );
    }
  }

  Future<void> _refreshContent() async {
    final categoryId = _selectedCategoryId;
    final categoryName = _selectedCategoryName;
    final categoryType = _currentContentType;
    _iptvService.dropCatalogCache();
    if (!mounted) return;
    setState(() {
      _isLoading = true;
      _errorMessage = '';
    });
    if (categoryName.isNotEmpty && categoryId.isNotEmpty) {
      await _loadCategoryContent(categoryId, categoryType);
    } else {
      await _loadContent();
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvoked: (didPop) {
        if (didPop) {
          return;
        }

        if (_selectedCategoryName.isNotEmpty) {
          // Eğer bir kategori içeriği görüntüleniyorsa, kategori listesine geri dön
          setState(() {
            _selectedCategoryName = '';
            _selectedCategoryId = '';
            _selectedCategoryContent = [];
          });
        } else {
          // Ana ekrandaysa, çıkış onayı diyaloğunu göster
          _showExitDialog();
        }
      },
      child: Scaffold(
        backgroundColor: context.palette.background,
        appBar: AppBar(
          title: Text(_selectedCategoryName.isNotEmpty
              ? _selectedCategoryName
              : _getAppBarTitle()),
          backgroundColor: context.accent,
          leading: _selectedCategoryName.isNotEmpty
              ? IconButton(
                  icon: const Icon(Icons.arrow_back),
                  onPressed: () {
                    setState(() {
                      _selectedCategoryName = '';
                      _selectedCategoryId = '';
                      _selectedCategoryContent = [];
                    });
                  },
                )
              : null,
          actions: [
            IconButton(
              icon: const Icon(Icons.search),
              onPressed: () {
                Navigator.push(
                  context,
                  PageRouteBuilder(
                    pageBuilder: (context, animation, secondaryAnimation) =>
                        const SearchScreen(),
                    transitionsBuilder:
                        (context, animation, secondaryAnimation, child) {
                      return FadeTransition(opacity: animation, child: child);
                    },
                    transitionDuration: const Duration(milliseconds: 100),
                  ),
                ).then((_) => _reloadContinueWatching());
              },
              tooltip: 'Ara',
            ),
            // Refresh butonu menüye taşındı
          ],
        ),
        drawer: Drawer(
          child: Material(
            color: context.palette.card,
            child: CustomScrollView(
              slivers: [
                SliverList.list(
                  children: [
                    DrawerHeader(
                      decoration: BoxDecoration(
                        color: context.accent,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'SUTU Player',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 24,
                            ),
                          ),
                          const SizedBox(height: 10),
                          Text(
                            'Kullanıcı: ${_iptvService.getUsername() ?? ''}',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 16,
                            ),
                          ),
                          const Spacer(),
                          FutureBuilder<PackageInfo>(
                            future: PackageInfo.fromPlatform(),
                            builder: (context, snapshot) {
                              final info = snapshot.data;
                              if (info == null) return const SizedBox.shrink();
                              return Text(
                                'v${info.version} (${info.buildNumber})',
                                style: const TextStyle(
                                  color: Colors.white70,
                                  fontSize: 12,
                                ),
                              );
                            },
                          ),
                        ],
                      ),
                    ),
                    ListTile(
                      title: Text(
                        'Anasayfa',
                        style: TextStyle(color: context.palette.text),
                      ),
                      leading: Icon(
                        Icons.home,
                        color: context.palette.text,
                      ),
                      onTap: () {
                        Navigator.pop(context);
                        _logout();
                      },
                    ),
                    ListTile(
                      title: Text(
                        'Favoriler',
                        style: TextStyle(color: context.palette.text),
                      ),
                      leading: Icon(
                        Icons.favorite,
                        color: context.palette.text,
                      ),
                      onTap: () {
                        Navigator.pop(context);
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (context) => const FavoritesScreen(),
                          ),
                        ).then((_) => _reloadContinueWatching());
                      },
                    ),
                    ListTile(
                      title: Text(
                        'İzleme Geçmişi',
                        style: TextStyle(color: context.palette.text),
                      ),
                      leading: Icon(
                        Icons.history,
                        color: context.palette.text,
                      ),
                      onTap: () {
                        Navigator.pop(context);
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (context) => const WatchHistoryScreen(),
                          ),
                        ).then((_) => _reloadContinueWatching());
                      },
                    ),
                    ListTile(
                      title: Text(
                        'Pro',
                        style: TextStyle(color: context.palette.text),
                      ),
                      leading: Icon(
                        Icons.workspace_premium_outlined,
                        color: context.palette.text,
                      ),
                      onTap: () {
                        Navigator.pop(context);
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (context) => const PaywallScreen(),
                          ),
                        );
                      },
                    ),
                    ListTile(
                      title: Text(
                        'Destek',
                        style: TextStyle(color: context.palette.text),
                      ),
                      leading: Icon(
                        Icons.support_agent,
                        color: context.palette.text,
                      ),
                      onTap: () {
                        Navigator.pop(context);
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (context) => const SupportScreen(),
                          ),
                        );
                      },
                    ),
                    ListTile(
                      title: Text(
                        'Yenile',
                        style: TextStyle(color: context.palette.text),
                      ),
                      leading: Icon(
                        Icons.refresh,
                        color: context.palette.text,
                      ),
                      onTap: () {
                        Navigator.pop(context);
                        unawaited(_refreshContent());
                      },
                    ),
                  ],
                ),
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onHorizontalDragStart: (_) => _proSwipeDx = 0,
                    onHorizontalDragUpdate: (d) => _proSwipeDx += d.delta.dx,
                    onHorizontalDragEnd: _onProSwipeEnd,
                    onHorizontalDragCancel: () => _proSwipeDx = 0,
                    child: const SizedBox(height: 120),
                  ),
                ),
              ],
            ),
          ),
        ),
        body: _buildBody(),
        bottomNavigationBar: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const BannerAdSlot(),
            BottomNavigationBar(
          currentIndex: _currentIndex,
          onTap: (index) {
            setState(() {
              _currentIndex = index;
              _selectedCategoryName = '';
              _selectedCategoryId = '';
              _selectedCategoryContent = [];
            });
            _loadContent();
          },
          type: BottomNavigationBarType.fixed,
          backgroundColor: context.palette.background,
          selectedItemColor: context.accent,
          unselectedItemColor: Colors.grey,
          items: const [
            BottomNavigationBarItem(
              icon: Icon(Icons.new_releases),
              label: 'Yeniler',
            ),
            BottomNavigationBarItem(
              icon: Icon(Icons.tv),
              label: 'TV Kanalları',
            ),
            BottomNavigationBarItem(
              icon: Icon(Icons.movie),
              label: 'Filmler',
            ),
            BottomNavigationBarItem(
              icon: Icon(Icons.video_library),
              label: 'Diziler',
            ),
          ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBody() {
    // Gate HTTP+parse bitmeden inebilir; o sırada siyah boşluk olmasın.
    if (_isLoading) {
      // Gate açıkken logoyu kökteki overlay çiziyor; burada yalnız zemin.
      return ValueListenableBuilder<int>(
        valueListenable: AppLoadingGate.listenable,
        builder: (context, depth, _) =>
            BrandLoadingCurtain(opaque: true, showLogo: depth == 0),
      );
    }

    if (_errorMessage.isNotEmpty) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(
              Icons.error_outline,
              color: Colors.red,
              size: 60,
            ),
            const SizedBox(height: 16),
            Text(
              _errorMessage,
              style: TextStyle(color: context.palette.text),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 24),
            ElevatedButton(
              onPressed: _loadContent,
              style: ElevatedButton.styleFrom(
                backgroundColor: context.accent,
              ),
              child: const Text('Tekrar Dene'),
            ),
          ],
        ),
      );
    }

    // Eğer bir kategori seçilmişse, o kategorinin içeriğini göster
    if (_selectedCategoryName.isNotEmpty) {
      return _buildCategoryContent();
    }

    // Eğer kategori seçilmemişse, tab içeriğine göre kategori listesini göster
    switch (_currentIndex) {
      case 0: // Yeniler
        return _buildNewContent();
      case 1: // TV Kanalları
        return _buildCategoryList();
      case 2: // Filmler
        return _buildCategoryList();
      case 3: // Diziler
        return _buildCategoryList();
      default:
        return Center(
          child: Text(
            'Bilinmeyen sekme',
            style: TextStyle(color: context.palette.text),
          ),
        );
    }
  }

  Widget _buildNewContent() {
    if (_latestMovies.isEmpty &&
        _latestSeries.isEmpty &&
        _latestChannels.isEmpty) {
      return Center(
        child: Text(
          'Yeni içerik bulunamadı',
          style: TextStyle(color: context.palette.text),
        ),
      );
    }

    return ListView(
      children: [
        if (_lastWatchedMovies.isNotEmpty) ...[
          _buildSectionHeader('İzlenen Filmler', _lastWatchedMovies.length),
          _buildWatchHorizontal(_lastWatchedMovies, 'movie'),
        ],
        if (_lastWatchedSeries.isNotEmpty) ...[
          _buildSectionHeader('İzlenen Diziler', _lastWatchedSeries.length),
          _buildWatchHorizontal(_lastWatchedSeries, 'series'),
        ],
        if (_latestMovies.isNotEmpty) ...[
          _buildSectionHeader('Son Eklenen Filmler', _latestMovies.length),
          _buildContentGrid(_latestMovies, 'movie'),
        ],
        if (_latestSeries.isNotEmpty) ...[
          _buildSectionHeader('Son Eklenen Diziler', _latestSeries.length),
          _buildContentGrid(_latestSeries, 'series'),
        ],
        if (_latestChannels.isNotEmpty) ...[
          _buildSectionHeader('Son Eklenen Kanallar', _latestChannels.length),
          _buildChannelsList(_latestChannels),
        ],
      ],
    );
  }

  Widget _buildCategoryList() {
    return ListView.separated(
      padding: const EdgeInsets.symmetric(vertical: 8),
      itemCount: _currentIndex == 1
          ? _liveCategories.length
          : _currentIndex == 2
              ? _movieCategories.length
              : _seriesCategories.length,
      separatorBuilder: (context, index) => const Divider(height: 1),
      itemBuilder: (context, index) {
        final category = _currentIndex == 1
            ? _liveCategories[index]
            : _currentIndex == 2
                ? _movieCategories[index]
                : _seriesCategories[index];
        return ListTile(
          leading: Icon(
            _getCategoryIcon(category['category_name']),
            color: context.palette.text,
          ),
          title: Text(
            category['category_name'] ?? 'Unknown',
            style: TextStyle(color: context.palette.text),
          ),
          onTap: () {
            setState(() {
              _selectedCategoryId = category['category_id'].toString();
              _selectedCategoryName = category['category_name'];
              _currentContentType = _currentIndex == 1
                  ? 'live'
                  : _currentIndex == 2
                      ? 'movie'
                      : 'series';
            });
            _loadCategoryContent(
              category['category_id'].toString(),
              _currentContentType,
            );
          },
        );
      },
    );
  }

  Widget _buildCategoryContent() {
    if (_selectedCategoryContent.isEmpty) {
      return Center(
        child: Text(
          'Bu kategoride içerik bulunamadı',
          style: TextStyle(color: context.palette.text),
        ),
      );
    }

    // GridView için sabit değerler
    const crossAxisCount = 3;
    const childAspectRatio = 0.7;
    const crossAxisSpacing = 8.0;
    const mainAxisSpacing = 8.0;
    const padding = EdgeInsets.all(8.0);

    return GridView.builder(
      padding: padding,
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: crossAxisCount,
        childAspectRatio: childAspectRatio,
        crossAxisSpacing: crossAxisSpacing,
        mainAxisSpacing: mainAxisSpacing,
      ),
      itemCount: _selectedCategoryContent.length,
      cacheExtent: 1000,
      addAutomaticKeepAlives: true,
      itemBuilder: (context, index) {
        final item = _selectedCategoryContent[index];
        final contentItem = ContentItem.fromJson(item, _currentContentType);

        return RepaintBoundary(
          child: Card(
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () async {
                try {
                  Log.d("DBG", 'Debug - Content item: $item');
                  Log.d("DBG",
                      'Debug - Current content type: $_currentContentType');
                  final contentId = _currentContentType == 'live'
                      ? item['stream_id'].toString()
                      : _currentContentType == 'movie'
                          ? item['stream_id'].toString()
                          : item['series_id'].toString();
                  Log.d("DBG", 'Debug - Content ID: $contentId');

                  if (_currentContentType == 'series') {
                    Log.d("DBG", 'Debug - Series ID: ${item['series_id']}');
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (context) => SeriesDetailScreen(
                          seriesItem: ContentItem.fromJson(item, 'series'),
                        ),
                      ),
                    ).then((_) => _reloadContinueWatching());
                    return;
                  }

                  String? streamUrl = await _iptvService.getStreamUrl(
                    streamId: contentId,
                    streamType: _currentContentType,
                  );
                  Log.d("DBG", 'Debug - Stream URL: $streamUrl');

                  if (streamUrl != null && mounted) {
                    final liveChannels = _currentContentType == 'live'
                        ? [
                            for (final raw in _selectedCategoryContent)
                              LiveChannel.xtream(raw),
                          ]
                        : null;
                    _playContent(
                      contentId,
                      streamUrl,
                      _currentContentType,
                      contentItem.name,
                      contentItem.streamIcon ?? '',
                      contentId,
                      channels: liveChannels,
                      channelIndex: _currentContentType == 'live' ? index : null,
                    );
                  } else if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Stream URL bulunamadı'),
                        duration: Duration(seconds: 3),
                      ),
                    );
                  }
                } catch (e) {
                  Log.d("DBG", 'Debug - Error getting stream URL: $e');
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text('Hata: ${e.toString()}'),
                        duration: const Duration(seconds: 3),
                      ),
                    );
                  }
                }
              },
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (contentItem.streamIcon != null &&
                      contentItem.streamIcon!.isNotEmpty)
                    CachedNetworkImage(
                      imageUrl: contentItem.streamIcon!,
                      fit: _currentContentType == 'live'
                          ? BoxFit.contain
                          : BoxFit.cover,
                      width: double.infinity,
                      height: double.infinity,
                      alignment: _currentContentType == 'live'
                          ? Alignment.center
                          : Alignment.topCenter,
                      memCacheWidth: 300,
                      memCacheHeight: 450,
                      cacheKey: contentItem.streamIcon,
                      maxHeightDiskCache: 450,
                      maxWidthDiskCache: 300,
                      placeholder: (context, url) =>
                          Container(color: context.palette.card),
                      errorWidget: (context, url, error) => Container(
                        color: context.palette.card,
                        child: Icon(
                          _currentContentType == 'live'
                              ? Icons.tv
                              : _currentContentType == 'movie'
                                  ? Icons.movie
                                  : Icons.video_library,
                          size: 30,
                          color: context.palette.text,
                        ),
                      ),
                    )
                  else
                    Container(
                      color: context.palette.card,
                      child: Icon(
                        _currentContentType == 'live'
                            ? Icons.tv
                            : _currentContentType == 'movie'
                                ? Icons.movie
                                : Icons.video_library,
                        size: 30,
                        color: context.palette.text,
                      ),
                    ),
                  Positioned(
                    bottom: 0,
                    left: 0,
                    right: 0,
                    child: Container(
                      padding: const EdgeInsets.all(4),
                      color: Colors.black54,
                      child: Text(
                        contentItem.name,
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Future<void> _playContent(
      String contentId,
      String streamUrl,
      String contentType,
      String name,
      String streamIcon,
      String historyId,
      {List<LiveChannel>? channels, int? channelIndex}) async {
    try {
      if (contentType == 'movie') {
        final movieDetails = await _iptvService.getMovieInfo(contentId);
        if (!mounted) return;

        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (context) => MovieDetailsScreen(
              contentId: contentId,
              streamUrl: streamUrl,
              movieDetails: movieDetails,
            ),
          ),
        ).then((_) => _reloadContinueWatching());
      } else {
        if (!mounted) return;
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (context) => PlayerScreen(
              streamUrl: streamUrl,
              contentId: contentId,
              contentType: contentType,
              name: name,
              streamIcon: streamIcon,
              historyId: historyId,
              channels: channels,
              channelIndex: channelIndex,
            ),
          ),
        ).then((_) => _reloadContinueWatching());
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Failed to load content: ${e.toString()}'),
          duration: const Duration(seconds: 3),
        ),
      );
    }
  }

  void _showExitDialog() {
    _showConfirmationDialog(
      title: 'Uygulamadan Çık',
      content: 'Uygulamadan çıkmak istediğinize emin misiniz?',
      confirmText: 'Çıkış',
      onConfirm: () {
        SystemNavigator.pop(); // Uygulamadan çık
      },
    );
  }

  void _showConfirmationDialog({
    required String title,
    required String content,
    required String confirmText,
    required VoidCallback onConfirm,
    String cancelText = 'İptal',
  }) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(content),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(cancelText),
          ),
          TextButton(
            onPressed: () {
              Navigator.pop(context);
              onConfirm();
            },
            child: Text(confirmText),
          ),
        ],
      ),
    );
  }

  String _getAppBarTitle() {
    switch (_currentIndex) {
      case 0:
        return 'Yeniler';
      case 1:
        return 'TV Kanalları';
      case 2:
        return 'Filmler';
      case 3:
        return 'Diziler';
      default:
        return 'Bilinmeyen sekme';
    }
  }

  IconData _getCategoryIcon(String categoryName) {
    final name = categoryName.toLowerCase();
    if (name.contains('film') || name.contains('movie')) {
      return Icons.movie;
    } else if (name.contains('dizi') || name.contains('series')) {
      return Icons.video_library;
    } else if (name.contains('spor') || name.contains('sport')) {
      return Icons.sports;
    } else if (name.contains('çocuk') || name.contains('kids')) {
      return Icons.child_care;
    } else if (name.contains('belgesel') || name.contains('documentary')) {
      return Icons.nature;
    } else {
      return Icons.tv;
    }
  }

  Widget _buildSectionHeader(String title, int count) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      child: Row(
        children: [
          Text(
            title,
            style: TextStyle(
              color: context.palette.text,
              fontSize: 18,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(
              color: context.accent,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              count.toString(),
              style: TextStyle(
                color: Colors.white,
                fontSize: 12,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildChannelsList(List<Map<String, dynamic>> channels) {
    return ListView.separated(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      cacheExtent: 100.0,
      itemCount: channels.length,
      separatorBuilder: (context, index) => const Divider(
        color: Colors.grey,
        height: 1,
        indent: 70,
      ),
      itemBuilder: (context, index) {
        final channel = channels[index];
        return ListTile(
          leading: channel['stream_icon'] != null &&
                  channel['stream_icon'].isNotEmpty
              ? CachedNetworkImage(
                  imageUrl: channel['stream_icon'],
                  width: 40,
                  height: 40,
                  fit: BoxFit.cover,
                  placeholder: (context, url) => Container(
                    width: 40,
                    height: 40,
                    color: context.palette.placeholder,
                    child: Icon(Icons.tv, color: context.palette.text, size: 20),
                  ),
                  errorWidget: (context, url, error) => Container(
                    width: 40,
                    height: 40,
                    color: context.palette.placeholder,
                    child: Icon(Icons.tv, color: context.palette.text, size: 20),
                  ),
                )
              : Container(
                  width: 40,
                  height: 40,
                  color: context.palette.placeholder,
                  child: Icon(Icons.tv, color: context.palette.text, size: 20),
                ),
          title: Text(
            channel['name'] ?? 'İsimsiz Kanal',
            style: TextStyle(color: context.palette.text),
          ),
          subtitle: channel['category_name'] != null
              ? Text(
                  channel['category_name'],
                  style: TextStyle(color: Colors.grey[400]),
                )
              : null,
          onTap: () => _openContent(
            ContentItem.fromJson(channel, 'live'),
            channels: [
              for (final item in channels) LiveChannel.xtream(item),
            ],
            channelIndex: index,
          ),
        );
      },
    );
  }

  Widget _buildContentGrid(
      List<Map<String, dynamic>> items, String contentType) {
    const crossAxisCount = 3;
    const childAspectRatio = 0.7;
    const crossAxisSpacing = 8.0;
    const mainAxisSpacing = 8.0;
    const padding = EdgeInsets.all(8.0);

    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      padding: padding,
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: crossAxisCount,
        childAspectRatio: childAspectRatio,
        crossAxisSpacing: crossAxisSpacing,
        mainAxisSpacing: mainAxisSpacing,
      ),
      itemCount: items.length,
      itemBuilder: (context, index) {
        final item = items[index];
        final iconUrl =
            contentType == 'series' ? item['cover'] : item['stream_icon'];
        final name = item['name'] ?? 'İsimsiz İçerik';

        final iconWidget = contentType == 'movie'
            ? const Icon(Icons.movie, size: 30, color: Colors.white)
            : const Icon(Icons.video_library, size: 30, color: Colors.white);

        return Card(
          clipBehavior: Clip.antiAlias,
          color: context.palette.card,
          child: InkWell(
            onTap: () => _openContent(ContentItem.fromJson(item, contentType)),
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (iconUrl != null && iconUrl.isNotEmpty)
                  CachedNetworkImage(
                    imageUrl: iconUrl,
                    fit: BoxFit.cover,
                    placeholder: (context, url) =>
                        Container(color: context.palette.placeholder),
                    errorWidget: (context, url, error) =>
                        Container(color: context.palette.placeholder, child: iconWidget),
                  )
                else
                  Container(color: context.palette.placeholder, child: iconWidget),
                Positioned(
                  bottom: 0,
                  left: 0,
                  right: 0,
                  child: Container(
                    padding: const EdgeInsets.all(4),
                    color: Colors.black54,
                    child: Text(
                      name,
                      style: TextStyle(color: Colors.white, fontSize: 12),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _openContent(
    ContentItem contentItem, {
    List<LiveChannel>? channels,
    int? channelIndex,
  }) async {
    try {
      final type = contentItem.streamType ?? 'live';

      if (type == 'series') {
        if (!mounted) return;
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (context) => SeriesDetailScreen(seriesItem: contentItem),
          ),
        ).then((_) => _reloadContinueWatching());
        return;
      }

      String streamUrl = contentItem.streamUrl ?? '';
      if (streamUrl.isEmpty) {
        final fetchedUrl = await _iptvService.getStreamUrl(
          streamId: contentItem.id,
          streamType: type,
        );
        streamUrl = fetchedUrl ?? '';
      }

      if (type == 'movie') {
        final movieDetails = await _iptvService.getMovieInfo(contentItem.id);
        if (!mounted) return;
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (context) => MovieDetailsScreen(
              contentId: contentItem.id,
              streamUrl: streamUrl,
              movieDetails: movieDetails,
            ),
          ),
        ).then((_) => _reloadContinueWatching());
      } else {
        if (!mounted) return;
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (context) => PlayerScreen(
              contentId: contentItem.id,
              streamUrl: contentItem.streamUrl ?? '',
              contentType: type,
              name: contentItem.name,
              streamIcon: contentItem.streamIcon,
              historyId: contentItem.historyId,
              channels: channels,
              channelIndex: channelIndex,
            ),
          ),
        ).then((_) => _reloadContinueWatching());
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text('İçerik yüklenirken hata oluştu: ${e.toString()}')),
      );
    }
  }

  Widget _buildWatchHorizontal(List<WatchHistory> items, String type) {
    return SizedBox(
      height: 200,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: items.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final h = items[index];
          if (h.historyId == null) return const SizedBox.shrink();
          final iconUrl = h.streamIcon;
          final name = h.name ?? '';
          final contentItem = ContentItem(
            id: h.historyId!,
            name: name,
            streamIcon: iconUrl,
            streamType: type,
            streamUrl: h.streamUrl,
            historyId: h.historyId!,
          );
          return SizedBox(
            width: 130,
            child: _buildCardForHorizontal(contentItem),
          );
        },
      ),
    );
  }

  Widget _buildCardForHorizontal(ContentItem item) {
    final iconUrl =
        item.streamType == 'series' ? item.streamIcon : item.streamIcon;
    final iconWidget = item.streamType == 'movie'
        ? Icon(Icons.movie, color: context.palette.text, size: 30)
        : Icon(Icons.video_library, color: context.palette.text, size: 30);
    return Card(
      clipBehavior: Clip.antiAlias,
      color: context.palette.card,
      child: InkWell(
        onTap: () => _openContent(item),
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (iconUrl != null && iconUrl.isNotEmpty)
              CachedNetworkImage(
                imageUrl: iconUrl,
                fit: BoxFit.cover,
                placeholder: (_, __) =>
                    Container(color: context.palette.placeholder),
                errorWidget: (_, __, ___) =>
                    Container(color: context.palette.placeholder, child: iconWidget),
              )
            else
              Container(color: context.palette.placeholder, child: iconWidget),
          ],
        ),
      ),
    );
  }
}

// Kategori listesi öğeleri için özel widget
class CategoryListItem extends StatelessWidget {
  final Map<String, dynamic> category;
  final String contentType;
  final VoidCallback onTap;

  const CategoryListItem({
    Key? key,
    required this.category,
    required this.contentType,
    required this.onTap,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    // Sabit değerler
    final iconColor = context.accent;
    final textColor = context.palette.text;
    final arrowColor = context.accent;
    const arrowSize = 16.0;

    // İçerik tipine göre ikon belirleme
    final IconData categoryIcon = contentType == 'live'
        ? Icons.tv
        : contentType == 'movie'
            ? Icons.movie
            : Icons.video_library;

    return ListTile(
      title: Text(
        category['category_name'] ?? 'İsimsiz Kategori',
        style: TextStyle(color: textColor),
      ),
      leading: Icon(
        categoryIcon,
        color: iconColor,
      ),
      trailing: Icon(
        Icons.arrow_forward_ios,
        color: arrowColor,
        size: arrowSize,
      ),
      onTap: onTap,
    );
  }
}
