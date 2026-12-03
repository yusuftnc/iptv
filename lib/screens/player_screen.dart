import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_vlc_player/flutter_vlc_player.dart';
import 'package:sutu_player/utils/logger.dart';
import '../models/content_item.dart';
import '../models/live_channel.dart';
import '../models/playlist_episode.dart';
import '../services/app_settings.dart';
import '../services/iptv_service.dart';
import '../services/database_service.dart';
import '../services/storage_service.dart';
import '../services/cloud_sync_service.dart';
import '../services/cast_service.dart';
import '../models/cast_pick_result.dart';
import '../services/ads_service.dart';
import '../services/purchase_service.dart';
import 'paywall_screen.dart';
import 'package:flutter_chrome_cast/entities.dart';
import 'package:flutter_chrome_cast/enums.dart';
import '../widgets/brand_pulse_logo.dart';
import '../widgets/cast_device_picker.dart';
import 'dart:async';
import 'dart:io' show Platform;
import 'dart:math' show max;
import 'dart:ui' show FontFeature;
import 'package:flutter/foundation.dart' show kIsWeb;

class PlayerScreen extends StatefulWidget {
  final String contentId;
  final String streamUrl;
  final String contentType;
  final String name;
  final String? streamIcon;
  final String historyId;
  final List<PlaylistEpisode>? playlist;
  final int? playlistIndex;
  final List<LiveChannel>? channels;
  final int? channelIndex;

  /// Önceki bölümden geçişte yatay kilit durumunu koru.
  final bool lockLandscape;

  /// Tek yayın adresinde katalog kaydı olmadığı için favori anlamsız.
  final bool allowFavorite;

  /// Canlı kanal zap'ı. Aynı oturumda okla geçişte tam ekran reklam yok.
  final bool skipPreRoll;

  const PlayerScreen({
    Key? key,
    required this.contentId,
    required this.streamUrl,
    required this.contentType,
    this.name = '',
    this.streamIcon,
    required this.historyId,
    this.playlist,
    this.playlistIndex,
    this.channels,
    this.channelIndex,
    this.lockLandscape = false,
    this.allowFavorite = true,
    this.skipPreRoll = false,
  }) : super(key: key);

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen> {
  VlcPlayerController? _controller;
  bool _isLoading = true;
  bool _hasPicture = false;
  bool _hasError = false;
  String _errorMessage = '';
  final IptvService _iptvService = IptvService();
  final DatabaseService _databaseService = DatabaseService();
  final StorageService _storageService = StorageService();
  bool _isFavorite = false;

  // Kontrol paneli için değişkenler
  bool _showControls = true;
  Timer? _hideControlsTimer;
  Timer? _positionUpdateTimer;
  bool _isDraggingProgress = false;
  double _currentVolume = 100;
  bool _isMuted = false;
  Map<int, String> _availableSubtitles = {}; // id -> name
  int? _currentSubtitleId; // VLC track id, -1 => Kapalı
  Map<int, String> _audioTracks = {};
  int? _currentAudioId;
  /// Yayının kendi açtığı ses parçası; TV doğrudan oynatırken de bunu çalar.
  int? _defaultAudioId;
  Duration _currentPosition = Duration.zero;
  Duration _totalDuration = Duration.zero;

  // Tam ekran değişkenini ekle
  bool _isFullScreen = false;
  bool? _immersiveLandscape;

  // Pozisyon ayarlama (resume) durumu
  bool _seekAttemptsStarted = false;
  int? _initialSeekPosition;
  bool _shouldSeekToInitialPosition = false;
  int _seekAttemptCount = 0;
  final int _maxSeekAttempts = 5;

  /// Resume seek bir kez yapıldı mı? Thrash'i önler (VLC hazır olunca tek seek).
  bool _initialSeekDone = false;
  Timer? _initialSeekFallbackTimer;

  /// Kaldığı yer henüz oynatıcıda görünmeden yazılan konum, kayıtlı süreyi ezmesin.
  bool _resumeSeekSettled = false;

  // İzleme geçmişi anahtarı. Canlı zap'ta kanal değişince güncellenir.
  late String _historyId;

  /// Oynatılan içeriğin kimliği. Widget alanları zap sırasında değişmez.
  late String _activeContentId;
  late String _activeName;
  String? _activeIcon;
  late String _activeStreamUrl;

  /// Eski bir init, zap'tan sonra controller'ı kapatmasın.
  int _playerEpoch = 0;
  int _zapToken = 0;
  Future<void> _zapChain = Future<void>.value();

  /// Canlı yayın görüntü vermezse arkada aynı adres, sonra diğer uzantı denenir.
  Timer? _playbackWatch;
  int _playbackTries = 0;
  bool _awaitingPicture = false;
  bool _playbackRetrying = false;

  /// player_api çözümledikten sonra kullanılan gerçek URL (veritabanına yazılır)
  String? _resolvedStreamUrl;

  List<PlaylistEpisode>? _playlist;
  int? _playlistIndex;
  List<LiveChannel>? _channels;
  int? _channelIndex;
  bool _handledEpisodeEnd = false;
  bool _showNextEpisodeCta = false;
  bool _autoPlayNext = true;

  /// Ses/altyazı tercihleri — seek sonrası VLC sıfırladığı için tekrar uygulanır.
  String? _preferredAudioLabel;
  String? _preferredSubtitleLabel;
  bool _audioPrefApplied = false;
  bool _subtitlePrefApplied = false;
  Timer? _trackPrefTimer;
  int _trackPrefAttempts = 0;
  int _lastAudioTracksCount = -1;
  int _lastSpuTracksCount = -1;
  bool _syncingTracks = false;

  String get _streamUrlForStorage =>
      (_resolvedStreamUrl != null && _resolvedStreamUrl!.isNotEmpty)
          ? _resolvedStreamUrl!
          : widget.streamUrl;

  String get _loadingLabel =>
      _activeName.isEmpty ? 'Video yükleniyor...' : _activeName;

  bool get _hasPreviousEpisode =>
      _playlist != null &&
      _playlistIndex != null &&
      _playlistIndex! > 0;

  bool get _hasNextEpisode =>
      _playlist != null &&
      _playlistIndex != null &&
      _playlistIndex! < _playlist!.length - 1;

  bool get _hasChannelList =>
      widget.contentType == 'live' && _channels != null && _channels!.isNotEmpty;

  bool get _hasPreviousChannel =>
      _hasChannelList && _channelIndex != null && _channelIndex! > 0;

  bool get _hasNextChannel =>
      _hasChannelList &&
      _channelIndex != null &&
      _channelIndex! < _channels!.length - 1;

  bool get _isRemotePlaying =>
      _googleCastControls
          ? _isCastPlaying
          : (_controller != null && _controller!.value.isPlaying);

  void _cancelSeekAttempts() {
    // Gelecekteki denemeleri engelle
    _seekAttemptCount = _maxSeekAttempts;
    _seekAttemptsStarted = true;
    _initialSeekDone = true;
    _initialSeekFallbackTimer?.cancel();
  }

  // Last saved position
  Duration? _lastSavedPosition;

  bool _isCasting = false;
  /// libvlc renderer: TV telefonun seçtiği sesi çalar, kontrol yerelde kalır.
  bool _vlcCasting = false;
  String? _vlcCastDeviceId;
  String? _vlcCastDeviceName;
  /// AirPlay: VLC yerine AVPlayer + sistem AirPlay picker kullanılır.
  bool _isAirPlaying = false;

  bool get _googleCastControls =>
      _isCasting && !_isAirPlaying && !_vlcCasting;
  StreamSubscription<GoogleCastSession?>? _castSessionSub;
  StreamSubscription<GoggleCastMediaStatus?>? _castMediaSub;
  StreamSubscription<Duration>? _castPositionSub;
  bool _resumingLocal = false;
  bool _stoppingCast = false;
  /// TV'ye son yüklenen yayın; bitiş bildirimi eski bölüme ait mi ayırt edilir.
  String? _castContentUrl;
  bool _castSawPlaying = false;
  bool _isCastPlaying = false;

  @override
  void initState() {
    super.initState();
    _historyId = widget.historyId;
    _activeContentId = widget.contentId;
    _activeName = widget.name;
    _activeIcon = widget.streamIcon;
    _activeStreamUrl = widget.streamUrl;
    _playlist = widget.playlist;
    _playlistIndex = widget.playlistIndex;
    _channels = widget.channels;
    _channelIndex = widget.channelIndex;
    _isFullScreen = widget.lockLandscape;

    _applyPlayerOrientations();
    // pushReplacement sırasında eski dispose bazen sonra çalışır; yönü pekiştir
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _applyPlayerOrientations();
      _syncPlayerSystemUi(MediaQuery.orientationOf(context));
    });

    _loadAutoPlaySetting();
    _loadTrackPreferences();
    _ensurePlaylist();

    _checkWatchPosition().then((_) async {
      if (!mounted) return;
      if (!widget.skipPreRoll) await AdsService.showPreRoll();
      if (!mounted) return;
      await _waitUntilResumed();
      if (!mounted) return;
      _initializePlayer();
      if (widget.allowFavorite) _checkIfFavorite();
      _startHideControlsTimer();
    });

    _castSessionSub = CastService.instance.sessionStream.listen((session) {
      if (!mounted || _stoppingCast || _resumingLocal) return;
      final connected =
          session?.connectionState == GoogleCastConnectState.connected;
      if (_googleCastControls && !connected) {
        setState(() => _isCasting = false);
        _resumeLocalAfterCast();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('TV bağlantısı kesildi')),
        );
      }
    });

    _castMediaSub = CastService.instance.mediaStatusStream.listen((status) {
      if (!mounted || !_googleCastControls) return;
      final playing = status?.playerState == CastMediaPlayerState.playing ||
          status?.playerState == CastMediaPlayerState.buffering;
      final media = status?.mediaInformation;
      if (playing &&
          media != null &&
          (media.contentId == _castContentUrl ||
              media.contentUrl?.toString() == _castContentUrl)) {
        _castSawPlaying = true;
      }
      final duration = media?.duration;
      setState(() {
        _isCastPlaying = playing;
        if (duration != null && duration > Duration.zero) {
          _totalDuration = duration;
        }
      });
      if (_castSawPlaying &&
          widget.contentType != 'live' &&
          status?.playerState == CastMediaPlayerState.idle &&
          status?.idleReason == GoogleCastMediaIdleReason.finished) {
        _castSawPlaying = false;
        unawaited(_onEpisodeEnded());
      }
    });

    _castPositionSub = CastService.instance.playerPositionStream.listen((pos) {
      if (!mounted || !_googleCastControls || _isDraggingProgress) {
        return;
      }
      setState(() => _currentPosition = pos);
      if ((pos.inSeconds % 5 == 0 ||
              (pos.inSeconds - (_lastSavedPosition?.inSeconds ?? 0)).abs() >=
                  5) &&
          pos.inSeconds > 0) {
        _updateWatchPosition();
        _lastSavedPosition = pos;
      }
    });
  }

  Future<void> _resumeLocalAfterCast() async {
    if (_resumingLocal) return;
    _resumingLocal = true;
    try {
      if (!mounted) return;
      if (_vlcCasting) {
        unawaited(CastService.instance.setKeepScreenOn(false));
      }
      if (_isCasting || _isAirPlaying) {
        setState(() {
          _isCasting = false;
          _vlcCasting = false;
          _vlcCastDeviceId = null;
          _vlcCastDeviceName = null;
          _isAirPlaying = false;
          _showControls = true;
        });
      } else if (mounted) {
        setState(() => _showControls = true);
      }

      await WidgetsBinding.instance.endOfFrame;
      await Future<void>.delayed(const Duration(milliseconds: 250));
      if (!mounted) return;

      final controller = _controller;
      final url = _streamUrlForStorage;
      final resumeAt = _currentPosition;

      if (controller == null || !controller.value.isInitialized) {
        await _initializePlayer();
        return;
      }

      final state = controller.value.playingState;
      final needsReload = state == PlayingState.stopped ||
          state == PlayingState.ended ||
          state == PlayingState.error ||
          url.isEmpty;

      try {
        if (needsReload && url.isNotEmpty) {
          await controller.setMediaFromNetwork(url, autoPlay: true);
        } else {
          await controller.play();
        }
      } catch (e) {
        Log.d('Cast', 'local play failed, reloading: $e');
        if (url.isNotEmpty) {
          try {
            await controller.setMediaFromNetwork(url, autoPlay: true);
          } catch (e2) {
            Log.d('Cast', 'setMedia failed: $e2');
            await _initializePlayer();
            return;
          }
        } else {
          await _initializePlayer();
          return;
        }
      }

      if (widget.contentType != 'live' && resumeAt.inSeconds > 5) {
        await Future<void>.delayed(const Duration(milliseconds: 400));
        try {
          await _controller?.seekTo(resumeAt);
          await _controller?.play();
        } catch (_) {}
      }

      if (mounted) setState(() {});
    } finally {
      _resumingLocal = false;
    }
  }

  void _applyPlayerOrientations() {
    if (_isFullScreen) {
      SystemChrome.setPreferredOrientations([
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
    } else {
      SystemChrome.setPreferredOrientations([
        DeviceOrientation.portraitUp,
        DeviceOrientation.portraitDown,
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
    }
  }

  void _restoreExitOrientations() {
    SystemChrome.setPreferredOrientations([
      DeviceOrientation.portraitUp,
      DeviceOrientation.portraitDown,
    ]);
  }

  static const _playerOverlayStyle = SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarBrightness: Brightness.dark,
    statusBarIconBrightness: Brightness.light,
    systemNavigationBarColor: Colors.transparent,
    systemNavigationBarDividerColor: Colors.transparent,
    systemNavigationBarIconBrightness: Brightness.light,
    systemNavigationBarContrastEnforced: false,
  );

  /// Dikey: sistem çubuklarının arkasına çiz (Android tuş / iOS çizgi).
  /// Yatay: tam immersive, sistem butonları gizlenir.
  void _syncPlayerSystemUi(Orientation orientation) {
    final landscape = orientation == Orientation.landscape;
    if (_immersiveLandscape == landscape) return;
    _immersiveLandscape = landscape;
    if (landscape) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    } else {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      SystemChrome.setSystemUIOverlayStyle(_playerOverlayStyle);
    }
  }

  void _restorePlayerSystemUi() {
    SystemChrome.setEnabledSystemUIMode(
      SystemUiMode.manual,
      overlays: SystemUiOverlay.values,
    );
  }

  Future<void> _loadTrackPreferences() async {
    final audio = await _storageService.getPreferredAudioTrack();
    final sub = await _storageService.getPreferredSubtitleTrack();
    if (!mounted) return;
    _preferredAudioLabel = audio;
    _preferredSubtitleLabel = sub;
    Log.d('DBG', 'Track prefs loaded audio=$audio sub=$sub');
  }

  Future<void> _loadAutoPlaySetting() async {
    try {
      final settings = await _databaseService.getUserSettings();
      if (mounted) {
        setState(() => _autoPlayNext = settings.autoPlayNext);
      } else {
        _autoPlayNext = settings.autoPlayNext;
      }
    } catch (_) {}
  }

  Future<void> _ensurePlaylist() async {
    if (widget.contentType != 'series') return;

    if (_playlist != null && _playlist!.isNotEmpty) {
      _playlistIndex ??=
          _playlist!.indexWhere((e) => e.id == _activeContentId);
      if (_playlistIndex == -1) _playlistIndex = null;
      if (mounted) setState(() {});
      return;
    }

    final seriesId = widget.historyId;
    if (seriesId.isEmpty) return;

    try {
      final episodesBySeason =
          await _iptvService.getSeriesEpisodes(seriesId);
      final seasons = episodesBySeason.keys.toList();
      seasons.sort((a, b) {
        final ai = int.tryParse(a);
        final bi = int.tryParse(b);
        if (ai != null && bi != null) return ai.compareTo(bi);
        return a.compareTo(b);
      });

      var seriesTitle = _activeName.trim();
      final titleMatch = RegExp(r'\s-\sS\d+E').firstMatch(seriesTitle);
      if (titleMatch != null && titleMatch.start > 0) {
        seriesTitle = seriesTitle.substring(0, titleMatch.start).trim();
      }

      final flat = <PlaylistEpisode>[];
      for (final season in seasons) {
        final eps = episodesBySeason[season] ?? [];
        for (final episode in eps) {
          final epNum = episode['episode_num'];
          final epLabel = (epNum == null || epNum.toString() == 'null')
              ? '?'
              : epNum.toString();
          final streamUrl = episode['container_extension'] != null &&
                  episode['container_extension'].toString().isNotEmpty
              ? '${_iptvService.getServerUrl()}/series/${_iptvService.getUsername()}/${_iptvService.getPassword()}/${episode['id']}.${episode['container_extension']}'
              : null;
          flat.add(PlaylistEpisode(
            id: episode['id'].toString(),
            name:
                '$seriesTitle - S${season}E$epLabel - ${episode['title'] ?? ''}',
            streamUrl: streamUrl,
            season: season,
            episodeLabel: epLabel,
          ));
        }
      }

      if (!mounted) return;
      setState(() {
        _playlist = flat;
        final idx = flat.indexWhere((e) => e.id == _activeContentId);
        _playlistIndex = idx >= 0 ? idx : null;
      });
    } catch (e) {
      Log.d('DBG', 'Playlist yüklenemedi: $e');
    }
  }

  Future<void> _checkIfFavorite() async {
    final isFavorite = await _databaseService.isFavorite(
      _activeContentId,
      refreshFromCloud: true,
    );
    if (mounted) {
      setState(() {
        _isFavorite = isFavorite;
      });
    }
  }

  Future<void> _toggleFavorite() async {
    if (_isFavorite) {
      await _databaseService.removeFavorite(_activeContentId);
    } else {
      await _databaseService.addFavorite(ContentItem(
        id: _activeContentId,
        name: _activeName,
        streamUrl: _streamUrlForStorage,
        streamType: widget.contentType,
        streamIcon: _activeIcon,
        historyId: _historyId,
      ));
    }

    if (!mounted) return;
    setState(() {
      _isFavorite = !_isFavorite;
    });
  }

  Future<void> _addToWatchHistory() async {
    try {
      Log.d("DBG",
          "Debug - İlk izleme pozisyonu kontrolü başlatılıyor: ${_activeContentId}");
      Log.d("DBG", "Debug - İzleme geçmişine ekleniyor: ${_activeContentId}");

      final existing = await _databaseService.getWatchPosition(_historyId);
      final sameVideo =
          existing != null && existing.contentId == _activeContentId;

      // Açılış kaydı pozisyon taşımaz. Aynı videonun kayıtlı yerini null ile ezmek
      // "Devam Et" düğmesini düşürür; kullanıcı seek bitmeden geri dönerse özellikle.
      await _databaseService.addToWatchHistory(ContentItem(
        id: _activeContentId,
        name: _activeName,
        streamUrl: _streamUrlForStorage,
        streamType: widget.contentType,
        streamIcon: _activeIcon,
        position: sameVideo ? existing.position : null,
        duration: sameVideo ? existing.duration : null,
        historyId: _historyId,
      ));
      Log.d("DBG", "Debug - İzleme geçmişine eklendi");
    } catch (e) {
      Log.d("DBG", "Debug - İzleme geçmişine eklenirken hata: $e");
    }
  }

  Future<void> _updateWatchPosition() async {
    try {
      if (_shouldSeekToInitialPosition && !_resumeSeekSettled) {
        Log.d("DBG",
            "Debug - Resume henüz oturmadı, kayıtlı pozisyon korunuyor");
        return;
      }
      if (_controller != null &&
          _currentPosition.inSeconds > 0 &&
          _totalDuration.inSeconds > 0 &&
          _currentPosition.inSeconds < _totalDuration.inSeconds) {
        Log.d("DBG",
            "Debug - İzleme pozisyonu güncelleniyor: ${_currentPosition.inSeconds} / ${_totalDuration.inSeconds}");
        Log.d("DBG", "Debug - ContentItem ID: ${_activeContentId}");

        final contentItem = ContentItem(
          id: _activeContentId,
          name: _activeName,
          streamUrl: _streamUrlForStorage,
          streamType: widget.contentType,
          streamIcon: _activeIcon,
          position: _currentPosition.inSeconds,
          duration: _totalDuration.inSeconds,
          historyId: _historyId,
        );

        await _databaseService.addToWatchHistory(contentItem);

        // Veritabanına kaydedilen pozisyonu doğrula
        final savedPosition =
            await _databaseService.getWatchPosition(_historyId);
        Log.d("DBG",
            "Debug - Kaydedilen pozisyon kontrolü: ${savedPosition?.position} / ${savedPosition?.duration}");
        Log.d("DBG", "Debug - İzleme pozisyonu güncellendi");
      } else {
        Log.d("DBG",
            "Debug - İzleme pozisyonu güncellenemiyor: ${_controller != null ? 'Controller var' : 'Controller yok'}, Pozisyon: ${_currentPosition.inSeconds}");
      }
    } catch (e) {
      Log.d("DBG", "Debug - İzleme pozisyonu güncellenirken hata: $e");
      Log.d("DBG", "Debug - Hata türü: ${e.runtimeType}");
    }
  }

  Future<void> _checkWatchPosition() async {
    try {
      // Canlı yayında süre/pozisyon genelde anlamsızdır; seek diyalogu ve seekTo siyah ekran/kilit yapabilir.
      if (widget.contentType == 'live') {
        return;
      }
      Log.d("DBG",
          "Debug - İzleme pozisyonu kontrol ediliyor: ${_activeContentId}");
      final watchHistory = await _databaseService.getWatchPosition(
        _historyId,
        refreshFromCloud: true,
      );
      Log.d("DBG",
          "Debug - Alınan izleme geçmişi: ${watchHistory?.position} / ${watchHistory?.duration}");
      Log.d("DBG",
          "Debug - İzleme geçmişi contentId: ${watchHistory?.contentId}");
      Log.d("DBG", "Debug - Current contentItem id: ${_activeContentId}");

      final sameEpisode = watchHistory?.contentId == _activeContentId;
      if (!sameEpisode && watchHistory != null) {
        Log.d("DBG",
            "Debug - Kayıt başka bir bölüme ait (${watchHistory.contentId} vs ${_activeContentId}), devam diyalogu atlanıyor");
      }

      if (watchHistory != null &&
          sameEpisode &&
          watchHistory.position != null &&
          watchHistory.position! > 10 &&
          watchHistory.duration != null &&
          watchHistory.position! < (watchHistory.duration! - 30)) {
        Log.d("DBG", "Debug - İzleme pozisyonu bulundu, diyalog gösteriliyor");

        if (mounted) {
          final result = await showDialog<bool>(
            context: context,
            barrierDismissible: false,
            builder: (context) => AlertDialog(
              title: const Text('Kaldığınız Yerden Devam Et'),
              content: Text(
                  'Bu içeriği daha önce ${_formatDuration(Duration(seconds: watchHistory.position!))} kadar izlediniz. Kaldığınız yerden devam etmek istiyor musunuz?'),
              actions: [
                TextButton(
                  onPressed: () {
                    // Baştan başla seçildiğinde pozisyonu sıfırla
                    _databaseService.addToWatchHistory(ContentItem(
                      id: _activeContentId,
                      name: _activeName,
                      streamUrl: _streamUrlForStorage,
                      streamType: widget.contentType,
                      streamIcon: _activeIcon,
                      position: 0,
                      duration: watchHistory.duration,
                      historyId: _historyId,
                    ));
                    Navigator.pop(context, false);
                  },
                  child: const Text('Hayır, Baştan Başla'),
                ),
                TextButton(
                  onPressed: () => Navigator.pop(context, true),
                  child: const Text('Evet, Devam Et'),
                ),
              ],
            ),
          );
          Log.d("DBG", "Debug - Kullanıcı tercihi: $result");

          if (result == true && _controller != null) {
            Log.d("DBG",
                "Debug - Video ${watchHistory.position!} saniyeye ilerletiliyor");

            // Birden fazla kez seekTo dene (controller'ın tamamen hazır olması için)
            try {
              await _controller!
                  .seekTo(Duration(seconds: watchHistory.position!));

              // Kontrol etmek için 1 saniye sonra tekrar dene
              Future.delayed(const Duration(seconds: 1), () async {
                if (_controller != null && mounted) {
                  final currentPos = _controller!.value.position.inSeconds;
                  Log.d("DBG",
                      "Debug - İlerleme sonrası pozisyon kontrolü: $currentPos");

                  // Eğer pozisyon hala başlangıçtaysa tekrar dene
                  if (currentPos < 3) {
                    Log.d("DBG",
                        "Debug - Pozisyon doğru ayarlanmamış, tekrar deneniyor");
                    await _controller!
                        .seekTo(Duration(seconds: watchHistory.position!));
                  }
                }
              });
            } catch (e) {
              Log.d("DBG", "Debug - seekTo sırasında hata: $e");

              // Diğer yöntemi dene
              Future.delayed(const Duration(seconds: 2), () async {
                if (_controller != null && mounted) {
                  try {
                    Log.d("DBG",
                        "Debug - Alternatif yöntemle ilerleme deneniyor");
                    await _controller!
                        .seekTo(Duration(seconds: watchHistory.position!));
                  } catch (e) {
                    Log.d("DBG",
                        "Debug - Alternatif ilerleme sırasında hata: $e");
                  }
                }
              });
            }
            Log.d("DBG", "Debug - Video pozisyon ayarlaması tamamlandı");
          }
        }
      } else {
        Log.d("DBG",
            "Debug - Devam diyalogu gösterilmedi (koşullar sağlanmadı)");
        if (watchHistory == null) {
          Log.d("DBG", "Debug - İzleme geçmişi bulunamadı");
        } else if (!sameEpisode) {
          Log.d("DBG",
              "Debug - Kayıt son izlenen bölüme (${watchHistory.contentId}) ait, şu anki bölüm ${_activeContentId}; bu bölüm baştan oynatılır");
        } else if (watchHistory.position == null) {
          Log.d("DBG", "Debug - İzleme pozisyonu null");
        } else if (watchHistory.position! <= 10) {
          Log.d("DBG",
              "Debug - İzleme pozisyonu çok kısa: ${watchHistory.position}");
        } else if (watchHistory.duration == null) {
          Log.d("DBG", "Debug - Video süresi null");
        } else if (watchHistory.position! >= (watchHistory.duration! - 30)) {
          Log.d("DBG",
              "Debug - İzleme pozisyonu videonun sonuna çok yakın: ${watchHistory.position} / ${watchHistory.duration}");
        }
      }
    } catch (e) {
      Log.d("DBG", 'Debug - İzleme pozisyonu kontrol edilirken hata: $e');
      Log.d("DBG", 'Debug - Hata türü: ${e.runtimeType}');
    }
  }

  /// Reklam kapanışı bazen oynatıcıdan sonra bir duraklatma daha yollar.
  Future<void> _playIfStillPaused() async {
    await Future<void>.delayed(const Duration(milliseconds: 400));
    final controller = _controller;
    if (!mounted || controller == null) return;
    if (controller.value.isPlaying || controller.value.isEnded) return;
    if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      return;
    }
    try {
      await controller.play();
    } catch (_) {}
  }

  /// Tam ekran reklam kapanırken uygulama kısa süre duraklar.
  /// Oynatıcı o anda kurulursa video açılır ama play basılana kadar durur.
  Future<void> _waitUntilResumed() async {
    if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
      await WidgetsBinding.instance.endOfFrame;
      return;
    }
    final done = Completer<void>();
    final listener = AppLifecycleListener(
      onResume: () {
        if (!done.isCompleted) done.complete();
      },
    );
    try {
      await done.future.timeout(const Duration(seconds: 2));
    } on TimeoutException {
      // Yaşam döngüsü gelmezse oynatıcı yine de kurulsun.
    } finally {
      listener.dispose();
    }
  }

  bool _initIsCurrent(int epoch) => mounted && epoch == _playerEpoch;

  Future<void> _initializePlayer() async {
    final epoch = ++_playerEpoch;
    try {
      if (!mounted) return;
      _playbackWatch?.cancel();
      _playbackTries = 0;
      _awaitingPicture = false;
      setState(() {
        _isLoading = true;
        _hasPicture = false;
        _hasError = false;
        _errorMessage = '';
      });

      // İçerik türüne göre stream URL'ini al
      String? streamUrl;

      final playlistUrl = _playlist
          ?.where((e) => e.id == _activeContentId)
          .map((e) => e.streamUrl)
          .whereType<String>()
          .where((url) => url.isNotEmpty)
          .firstOrNull;

      if (_activeStreamUrl.isNotEmpty) {
        streamUrl = _activeStreamUrl;
        Log.d("DBG", 'Debug - ContentItem\'dan URL kullanılıyor: $streamUrl');
      } else if (playlistUrl != null) {
        streamUrl = playlistUrl;
        Log.d("DBG", 'Debug - Bölüm listesinden URL kullanılıyor: $streamUrl');
      } else {
        // Yoksa, servis üzerinden URL'i al
        final streamType = widget.contentType ?? 'live';

        // Eğer dizi bölümü ise, özel işlem yap
        if (streamType == 'series' && _activeContentId.isNotEmpty) {
          // Dizi bölüm ID'sini kullanarak stream URL'ini al
          streamUrl = await _iptvService.getStreamUrl(
            streamId: _activeContentId,
            streamType: 'series',
          );

          // Eğer URL alınamazsa, alternatif formatları dene
          if (streamUrl == null || streamUrl.isEmpty) {
            final serverUrl = _iptvService.getServerUrl();
            final username = _iptvService.getUsername();
            final password = _iptvService.getPassword();

            if (serverUrl != null && username != null && password != null) {
              // Farklı formatları dene
              final formats = [
                '$serverUrl/series/$username/$password/${_activeContentId}.mp4',
                '$serverUrl/series/$username/$password/${_activeContentId}.mkv',
                '$serverUrl/series/$username/$password/${_activeContentId}.ts',
                '$serverUrl/series/$username/$password/${_activeContentId}.m3u8',
                '$serverUrl/series/$username/$password/series/${_activeContentId}.mp4',
                '$serverUrl/series/$username/$password/series/${_activeContentId}.mkv',
                '$serverUrl/series/$username/$password/series/${_activeContentId}.ts',
                '$serverUrl/series/$username/$password/series/${_activeContentId}.m3u8',
              ];

              // İlk formatı kullan (daha sonra diğerlerini deneyebiliriz)
              streamUrl = formats.first;
              Log.d("DBG", 'Debug - Alternatif URL kullanılıyor: $streamUrl');
            }
          }
        } else {
          // Normal içerik için stream URL'ini al
          streamUrl = await _iptvService.getStreamUrl(
            streamId: _activeContentId,
            streamType: streamType,
          );
        }
        Log.d("DBG", 'Debug - Servis üzerinden URL alındı: $streamUrl');
      }
      Log.d("DBG", 'Debug - Stream URL: $streamUrl');
      Log.d("DBG", 'Debug - Content Type: ${widget.contentType}');
      Log.d("DBG", 'Debug - Content ID: ${_activeContentId}');

      if (streamUrl == null || streamUrl.isEmpty) {
        throw Exception('Stream URL bulunamadı');
      }
      _activeStreamUrl = streamUrl;
      _resolvedStreamUrl = streamUrl;

      // İlk önce izleme pozisyonunu al
      Log.d("DBG",
          "Debug - Video yüklenmeden önce izleme pozisyonu kontrol ediliyor.");
      final watchHistory = await _databaseService.getWatchPosition(_historyId);
      if (!_initIsCurrent(epoch)) return;
      Log.d("DBG",
          "Debug - İzleme geçmişi: ${watchHistory?.position} / ${watchHistory?.duration}");

      // İzleme pozisyonu uygun mu kontrol et
      bool shouldResume = false;
      int? resumePosition;

      final recordMatchesThisVideo =
          watchHistory?.contentId == _activeContentId;
      if (widget.contentType != 'live' &&
          watchHistory != null &&
          recordMatchesThisVideo &&
          watchHistory.position != null &&
          watchHistory.position! > 10 &&
          watchHistory.duration != null &&
          watchHistory.position! < (watchHistory.duration! - 30)) {
        shouldResume = true;
        resumePosition = watchHistory.position;
        Log.d("DBG", "Debug - Video ${resumePosition} saniyeden devam edecek");
      } else if (watchHistory != null &&
          !recordMatchesThisVideo &&
          widget.contentType == 'series') {
        Log.d("DBG",
            "Debug - Veritabanındaki kayıt başka bölüm; otomatik seek yapılmıyor");
      }

      // İzleme pozisyonu uygulama başlatılacağı pozisyonu (seekTo pozisyonunu) kaydet
      // Bunu yapmamızın sebebi onInit sırasında kullanmak yerine, daha sonra kullanabilmek
      final castingOnTv = _googleCastControls;
      _initialSeekPosition = resumePosition;
      _shouldSeekToInitialPosition = shouldResume && !castingOnTv;

      if (!_initIsCurrent(epoch)) return;

      final previous = _controller;
      _controller = null;
      if (previous != null) {
        try {
          await previous.dispose();
        } catch (e) {
          Log.d('DBG', 'Debug - Eski oynatıcı kapanırken: $e');
        }
      }
      if (!_initIsCurrent(epoch)) return;

      // Yeni controller oluştur. Canlıda tampon kısa tutulur; zap bekletmesin.
      final initialOptions = VlcPlayerOptions(
        advanced: VlcAdvancedOptions([
          VlcAdvancedOptions.networkCaching(
            // VOD: telefon üzerinden TV'ye aktarmada kısa tampon donmaya açık.
            widget.contentType == 'live' ? 800 : 5000,
          ),
        ]),
        http: VlcHttpOptions([
          VlcHttpOptions.httpReconnect(true),
          // API tarafıyla aynı UA; bazı paneller LibVLC varsayılanını 401 kesiyor.
          VlcHttpOptions.httpUserAgent('Mozilla/5.0'),
        ]),
        video: VlcVideoOptions([
          VlcVideoOptions.dropLateFrames(true),
          VlcVideoOptions.skipFrames(true),
        ]),
      );
      Log.d("DBG", "Debug - VLC Player controller oluşturuluyor");

      // Controller'ı eğer izleme pozisyonu varsa ve bu bir film/diziyse (live değilse)
      // autoPlay:false ile başlat, böylece ilk frame'de pozisyona atlaması daha kolay olur
      final isLiveContent = widget.contentType == 'live';
      final shouldAutoPlay = !castingOnTv && (isLiveContent || !shouldResume);

      _controller = VlcPlayerController.network(
        streamUrl,
        autoPlay: shouldAutoPlay,
        options: initialOptions,
      );

      // Pozisyon güncelleme timeri başlat
      _startPositionUpdateTimer();

      if (castingOnTv && _castContentUrl != streamUrl) {
        unawaited(_loadOnConnectedTv(
          streamUrl,
          Duration(seconds: shouldResume ? resumePosition ?? 0 : 0),
        ));
      }

      // Controller hazır olduğunda çalışacak listener
      _controller!.addOnInitListener(() async {
        Log.d("DBG", "Debug - Video controller initialize oldu");
        _defaultAudioId = null;
        _startTrackPreferenceWatcher();
        await _syncPreferredTracks(force: true);

        if (!shouldAutoPlay) {
          Log.d("DBG", "Debug - Pozisyon ayarlanana kadar video duraklatıldı");
        } else {
          try {
            await _controller?.play();
          } catch (_) {}
          unawaited(_playIfStillPaused());
        }

        if (_shouldSeekToInitialPosition && _initialSeekPosition != null) {
          Log.d("DBG",
              "Debug - Resume gerekli; oynatma başlatılıyor, gerçekten oynayınca seek yapılacak");
          // Oynatmayı başlat ki 'gerçekten oynuyor' sinyali gelsin; seek tam o
          // anda tek sefer yapılır. Hazır olmadan seek etmek thrash'e yol açıyordu.
          try {
            await _controller!.play();
          } catch (_) {}
          _scheduleInitialSeekFallback(_initialSeekPosition!);
        }
      });

      // Video durumunu dinlemek için listener ekleniyor
      _controller!.addListener(() {
        if (_controller == null || !mounted) return;

        final v = _controller!.value;
        if (v.isPlaying && (_awaitingPicture || !_hasPicture)) {
          _notePictureArrived();
          if (!_hasPicture) setState(() => _hasPicture = true);
        } else if (_awaitingPicture &&
            v.playingState == PlayingState.error &&
            !_playbackRetrying) {
          _playbackWatch?.cancel();
          unawaited(_retryIfNoPicture());
        }
        if (v.isInitialized &&
            v.isPlaying &&
            v.position.inSeconds > 0 &&
            _shouldSeekToInitialPosition &&
            _initialSeekPosition != null &&
            !_initialSeekDone) {
          Log.d("DBG",
              "Debug - Video gerçekten oynamaya başladı, resume pozisyonuna gidiliyor");
          unawaited(_performInitialSeek(_initialSeekPosition!));
        }

        // Track sayısı değişince / oynatma başlayınca tercihleri yeniden uygula
        if (v.isInitialized &&
            (v.audioTracksCount != _lastAudioTracksCount ||
                v.spuTracksCount != _lastSpuTracksCount ||
                (v.isPlaying &&
                    (!_audioPrefApplied || !_subtitlePrefApplied)))) {
          _lastAudioTracksCount = v.audioTracksCount;
          _lastSpuTracksCount = v.spuTracksCount;
          _syncPreferredTracks();
        }
      });

      if (!_initIsCurrent(epoch)) return;
      setState(() {
        _isLoading = false;
      });

      // İzleme geçmişine ekle (başlangıç kaydı)
      _addToWatchHistory();
      _armPlaybackWatch();
    } catch (e) {
      Log.d("DBG", 'Debug - Hata oluştu: $e');
      Log.d("DBG", 'Debug - Hata türü: ${e.runtimeType}');
      if (!_initIsCurrent(epoch)) return;
      setState(() {
        _hasError = true;
        _errorMessage = 'Video oynatıcı başlatılamadı: ${e.toString()}';
        _isLoading = false;
      });
    }
  }

  void _armPlaybackWatch() {
    if (widget.contentType != 'live' || _hasPicture || _googleCastControls) {
      return;
    }
    _playbackWatch?.cancel();
    _awaitingPicture = true;
    _playbackWatch = Timer(const Duration(seconds: 7), () {
      unawaited(_retryIfNoPicture());
    });
  }

  void _notePictureArrived() {
    if (!_awaitingPicture && _hasPicture) return;
    _awaitingPicture = false;
    _playbackTries = 0;
    _playbackWatch?.cancel();
    if (widget.contentType == 'live') {
      _iptvService.rememberWorkingLiveUrl(_activeStreamUrl);
    }
  }

  String? _alternateLiveUrl(String url) {
    if (url.contains('.m3u8')) return url.replaceFirst('.m3u8', '.ts');
    if (url.contains('.ts')) return url.replaceFirst('.ts', '.m3u8');
    return null;
  }

  Future<void> _retryIfNoPicture() async {
    if (_playbackRetrying ||
        !mounted ||
        _hasPicture ||
        !_awaitingPicture ||
        _googleCastControls) {
      return;
    }
    if (widget.contentType != 'live') return;
    _playbackRetrying = true;
    _playbackWatch?.cancel();
    try {
      _playbackTries++;
      if (_playbackTries > 2) {
        _awaitingPicture = false;
        if (!mounted) return;
        setState(() {
          _hasError = true;
          _isLoading = false;
          _errorMessage = 'Yayın açılmadı. Bir kez daha deneyebilirsin.';
        });
        return;
      }

      var url = _activeStreamUrl;
      if (_playbackTries == 2) {
        final alt = _alternateLiveUrl(url);
        if (alt != null && alt != url) {
          url = alt;
          _activeStreamUrl = url;
          _resolvedStreamUrl = url;
          _iptvService.dropCachedStreamFormat('live');
          Log.d('DBG', 'Yayın diğer adres biçimiyle deneniyor');
        }
      } else {
        Log.d('DBG', 'Görüntü gelmedi, yayın yeniden deneniyor');
      }

      final controller = _controller;
      if (controller == null || !controller.value.isInitialized) return;
      try {
        await controller.setMediaFromNetwork(url, autoPlay: true);
      } catch (e) {
        Log.d('DBG', 'Yeniden deneme olmadı: $e');
      }
    } finally {
      _playbackRetrying = false;
    }
    if (mounted && _awaitingPicture && !_hasPicture) _armPlaybackWatch();
  }

  void _startHideControlsTimer() {
    _hideControlsTimer?.cancel();
    _hideControlsTimer = Timer(const Duration(seconds: 5), () {
      if (mounted && !_isDraggingProgress) {
        setState(() {
          _showControls = false;
        });
      }
    });
  }

  void _toggleControls() {
    setState(() {
      _showControls = !_showControls;
      if (_showControls) {
        _startHideControlsTimer();
      }
    });
  }

  Future<void> _seekForward() async {
    if (_googleCastControls) {
      await CastService.instance.seekBy(const Duration(seconds: 10));
      _startHideControlsTimer();
      return;
    }
    if (_controller != null) {
      final currentPos = _controller!.value.position.inSeconds;
      _controller!.seekTo(Duration(seconds: currentPos + 10));
      _audioPrefApplied = false;
      _subtitlePrefApplied = false;
      Future.delayed(const Duration(milliseconds: 400), () {
        if (mounted) _syncPreferredTracks(force: true);
      });
      _startHideControlsTimer();
    }
  }

  Future<void> _seekBackward() async {
    if (_googleCastControls) {
      await CastService.instance.seekBy(const Duration(seconds: -10));
      _startHideControlsTimer();
      return;
    }
    if (_controller != null) {
      final currentPos = _controller!.value.position.inSeconds;
      _controller!.seekTo(Duration(seconds: max(0, currentPos - 10)));
      _audioPrefApplied = false;
      _subtitlePrefApplied = false;
      Future.delayed(const Duration(milliseconds: 400), () {
        if (mounted) _syncPreferredTracks(force: true);
      });
      _startHideControlsTimer();
    }
  }

  void _setVolume(double value) {
    if (_controller != null) {
      setState(() {
        _currentVolume = value.clamp(0.0, 100.0);
        _isMuted = _currentVolume == 0;
        _controller!.setVolume(_currentVolume.toInt());
      });
      _startHideControlsTimer();
    }
  }

  void _toggleMute() {
    if (_controller != null) {
      setState(() {
        if (_isMuted) {
          // Unmute
          _isMuted = false;
          _controller!.setVolume(_currentVolume.toInt());
        } else {
          // Mute
          _isMuted = true;
          _controller!.setVolume(0);
        }
      });
      _startHideControlsTimer();
    }
  }

  Future<void> _loadSubtitles() async {
    await _syncPreferredTracks(force: true);
  }

  Future<void> _setSubtitle(int trackId) async {
    if (_controller == null) return;
    try {
      await _controller!.setSpuTrack(trackId);
      setState(() {
        _currentSubtitleId = trackId;
      });
      final label = trackId == -1
          ? StorageService.subtitleOffSentinel
          : (_availableSubtitles[trackId] ?? 'Altyazı $trackId');
      _preferredSubtitleLabel = label;
      _subtitlePrefApplied = true;
      await _storageService.savePreferredSubtitleTrack(label);
      Log.d('DBG', 'Subtitle preference saved: $label');
      if (_isCasting && trackId != -1 && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Altyazı TV’ye aktarılamıyor, yalnızca telefonda görünür.'),
          ),
        );
      }
      _startHideControlsTimer();
    } catch (e) {
      Log.d("DBG", 'Altyazı seçilirken hata: $e');
    }
  }

  void _startTrackPreferenceWatcher() {
    _trackPrefTimer?.cancel();
    _trackPrefAttempts = 0;
    _audioPrefApplied = false;
    _subtitlePrefApplied = false;
    _trackPrefTimer = Timer.periodic(const Duration(seconds: 1), (timer) async {
      if (!mounted || _controller == null) {
        timer.cancel();
        return;
      }
      _trackPrefAttempts++;
      await _syncPreferredTracks();
      if ((_audioPrefApplied && _subtitlePrefApplied) ||
          _trackPrefAttempts >= 45) {
        timer.cancel();
      }
    });
  }

  /// Seek/play sonrası VLC varsayılana dönebiliyor; gerçek track id ile doğrula.
  Future<void> _syncPreferredTracks({bool force = false}) async {
    if (_controller == null || !mounted) return;
    if (_syncingTracks) return;
    _syncingTracks = true;
    try {
      if (_preferredAudioLabel == null && _preferredSubtitleLabel == null) {
        await _loadTrackPreferences();
      }

      Map<int, String> audioTracks = _audioTracks;
      Map<int, String> spuTracks = _availableSubtitles;
      try {
        audioTracks = await _controller!.getAudioTracks();
      } catch (_) {}
      try {
        spuTracks = await _controller!.getSpuTracks();
      } catch (_) {}

      int? activeAudio;
      int? activeSpu;
      try {
        activeAudio = await _controller!.getAudioTrack();
      } catch (_) {}
      try {
        activeSpu = await _controller!.getSpuTrack();
      } catch (_) {}

      if (_defaultAudioId == null &&
          activeAudio != null &&
          activeAudio >= 0 &&
          audioTracks.containsKey(activeAudio)) {
        _defaultAudioId = activeAudio;
        Log.d('DBG',
            'Default audio: $activeAudio (${audioTracks[activeAudio]}) tracks=$audioTracks');
      }

      if (mounted) {
        setState(() {
          if (audioTracks.isNotEmpty) _audioTracks = audioTracks;
          if (spuTracks.isNotEmpty) _availableSubtitles = spuTracks;
          if (activeAudio != null) _currentAudioId = activeAudio;
          _currentSubtitleId = activeSpu ?? _currentSubtitleId ?? -1;
        });
      }

      // --- Ses ---
      final audioPref = _preferredAudioLabel;
      if (audioPref != null &&
          audioPref.isNotEmpty &&
          audioTracks.isNotEmpty &&
          (!_audioPrefApplied || force)) {
        final matchId = _findBestTrackId(audioTracks, audioPref);
        if (matchId != null) {
          if (activeAudio != matchId) {
            try {
              await _controller!.setAudioTrack(matchId);
              await Future.delayed(const Duration(milliseconds: 250));
              activeAudio = await _controller!.getAudioTrack();
            } catch (e) {
              Log.d('DBG', 'setAudioTrack failed: $e');
            }
          }
          if (activeAudio == matchId) {
            _audioPrefApplied = true;
            if (mounted) setState(() => _currentAudioId = matchId);
            Log.d('DBG', 'Audio pref OK: $audioPref -> $matchId');
          } else {
            _audioPrefApplied = false;
            Log.d('DBG',
                'Audio pref pending: want $matchId got $activeAudio ($audioPref)');
          }
        } else {
          Log.d('DBG', 'Audio pref no match for "$audioPref" in $audioTracks');
        }
      } else if (audioPref == null || audioPref.isEmpty) {
        _audioPrefApplied = true; // tercih yok
      }

      // --- Altyazı ---
      final subPref = _preferredSubtitleLabel;
      if (subPref != null && (!_subtitlePrefApplied || force)) {
        if (subPref == StorageService.subtitleOffSentinel) {
          if (activeSpu != -1) {
            try {
              await _controller!.setSpuTrack(-1);
              await Future.delayed(const Duration(milliseconds: 250));
              activeSpu = await _controller!.getSpuTrack();
            } catch (_) {}
          }
          if (activeSpu == -1 || activeSpu == null) {
            _subtitlePrefApplied = true;
            if (mounted) setState(() => _currentSubtitleId = -1);
          } else {
            _subtitlePrefApplied = false;
          }
        } else if (spuTracks.isNotEmpty) {
          final matchId = _findBestTrackId(spuTracks, subPref);
          if (matchId != null) {
            if (activeSpu != matchId) {
              try {
                await _controller!.setSpuTrack(matchId);
                await Future.delayed(const Duration(milliseconds: 250));
                activeSpu = await _controller!.getSpuTrack();
              } catch (e) {
                Log.d('DBG', 'setSpuTrack failed: $e');
              }
            }
            if (activeSpu == matchId) {
              _subtitlePrefApplied = true;
              if (mounted) setState(() => _currentSubtitleId = matchId);
              Log.d('DBG', 'Subtitle pref OK: $subPref -> $matchId');
            } else {
              _subtitlePrefApplied = false;
              Log.d('DBG',
                  'Subtitle pref pending: want $matchId got $activeSpu ($subPref)');
            }
          } else {
            Log.d('DBG', 'Subtitle pref no match for "$subPref" in $spuTracks');
          }
        }
      } else if (subPref == null) {
        _subtitlePrefApplied = true;
      }
    } finally {
      _syncingTracks = false;
    }
  }

  Future<void> _applyPreferredSubtitle() async {
    await _syncPreferredTracks(force: true);
  }

  Future<void> _applyPreferredAudio() async {
    await _syncPreferredTracks(force: true);
  }

  void _startPositionUpdateTimer() {
    _positionUpdateTimer?.cancel();
    _positionUpdateTimer =
        Timer.periodic(const Duration(milliseconds: 500), (timer) {
      if (_googleCastControls) return;
      if (_controller != null && mounted) {
        final position = _controller!.value.position;
        final duration = _controller!.value.duration;
        final isEnded = _controller!.value.isEnded;

        if (position.inMilliseconds >= 0 && duration.inMilliseconds > 0) {
          final remaining = duration - position;
          final nearEnd = remaining.inSeconds <= 120 &&
              remaining.inSeconds > 0 &&
              _hasNextEpisode;

          setState(() {
            _currentPosition = position;
            _totalDuration = duration;
            _showNextEpisodeCta = nearEnd;
          });

          final resumeTarget = _initialSeekPosition;
          if (_shouldSeekToInitialPosition &&
              !_resumeSeekSettled &&
              resumeTarget != null &&
              position.inSeconds + 15 >= resumeTarget) {
            _resumeSeekSettled = true;
          }

          if ((position.inSeconds % 5 == 0 ||
                  (position.inSeconds - (_lastSavedPosition?.inSeconds ?? 0))
                          .abs() >=
                      5) &&
              position.inSeconds != _lastSavedPosition?.inSeconds &&
              position.inSeconds > 0 &&
              !isEnded) {
            _updateWatchPosition();
            _lastSavedPosition = position;
          }
        }

        if (isEnded && !_handledEpisodeEnd) {
          _onEpisodeEnded();
        }
      }
    });
  }

  Future<void> _onEpisodeEnded() async {
    if (_handledEpisodeEnd) return;
    _handledEpisodeEnd = true;

    // Bölüm bitti: pozisyonu sona yakın kaydet ki "Devam Et" yanlış yerden açılmasın
    if (_totalDuration.inSeconds > 0) {
      try {
        await _databaseService.addToWatchHistory(ContentItem(
          id: _activeContentId,
          name: _activeName,
          streamUrl: _streamUrlForStorage,
          streamType: widget.contentType,
          streamIcon: _activeIcon,
          position: _totalDuration.inSeconds,
          duration: _totalDuration.inSeconds,
          historyId: _historyId,
        ));
      } catch (_) {}
    }

    if (_autoPlayNext && _hasNextEpisode) {
      _playAdjacentEpisode(1);
      return;
    }

    // Sonraki yoksa başa sarılabilir durumda bırak; play butonu stop+play ile çalışır
    if (mounted) {
      setState(() {
        _showControls = true;
        _showNextEpisodeCta = _hasNextEpisode;
      });
    }
  }

  /// Bölüm aynı oynatıcıda değişir; TV bağlantısı (Cast oturumu veya VLC
  /// renderer) kopmaz.
  void _playAdjacentEpisode(int delta) {
    if (_playlist == null || _playlistIndex == null || !mounted) return;
    final nextIndex = _playlistIndex! + delta;
    if (nextIndex < 0 || nextIndex >= _playlist!.length) return;

    if (!_handledEpisodeEnd && _currentPosition.inSeconds > 0) {
      unawaited(_updateWatchPosition());
    }

    final next = _playlist![nextIndex];
    final token = ++_zapToken;
    _initialSeekFallbackTimer?.cancel();

    setState(() {
      _playlistIndex = nextIndex;
      _activeContentId = next.id;
      _activeName = next.name;
      _activeStreamUrl = next.streamUrl ?? '';
      _resolvedStreamUrl =
          _activeStreamUrl.isNotEmpty ? _activeStreamUrl : null;
      _currentPosition = Duration.zero;
      _totalDuration = Duration.zero;
      _lastSavedPosition = null;
      // Eski medya hâlâ "bitti" görünürken bitiş tekrar tetiklenmesin.
      _handledEpisodeEnd = true;
      _showNextEpisodeCta = false;
      _showControls = true;
      _hasError = false;
      _initialSeekPosition = null;
      _shouldSeekToInitialPosition = false;
      _initialSeekDone = false;
      _resumeSeekSettled = false;
      _seekAttemptsStarted = false;
    });

    final pending = _zapChain.catchError((Object _) {}).then((_) async {
      if (!mounted || token != _zapToken) return;
      var url = _activeStreamUrl;
      if (url.isEmpty) {
        try {
          url = await _iptvService.getStreamUrl(
                streamId: next.id,
                streamType: 'series',
              ) ??
              '';
        } catch (_) {
          url = '';
        }
      }
      if (!mounted || token != _zapToken) return;
      if (url.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Bölüm açılamadı')),
        );
        return;
      }
      _activeStreamUrl = url;
      _resolvedStreamUrl = url;

      final controller = _controller;
      if (controller == null || !controller.value.isInitialized) {
        _handledEpisodeEnd = false;
        await _initializePlayer();
      } else {
        _playerEpoch++;
        final castingOnTv = _googleCastControls;
        try {
          _defaultAudioId = null;
          await controller.setMediaFromNetwork(url, autoPlay: !castingOnTv);
          for (var i = 0; controller.value.isEnded && i < 20; i++) {
            await Future<void>.delayed(const Duration(milliseconds: 250));
          }
          if (!mounted || token != _zapToken) return;
          _handledEpisodeEnd = false;
          _audioPrefApplied = false;
          _subtitlePrefApplied = false;
          _startTrackPreferenceWatcher();
          final vlcDeviceId = _vlcCastDeviceId;
          if (castingOnTv) {
            await _loadOnConnectedTv(url, Duration.zero);
          } else if (_vlcCasting && vlcDeviceId != null) {
            unawaited(_refreshVlcCastAudio(controller, vlcDeviceId, token));
          }
        } catch (e) {
          Log.d('DBG', 'Bölüm geçişi oynatıcıda değişmedi: $e');
          if (!mounted || token != _zapToken) return;
          _handledEpisodeEnd = false;
          await _initializePlayer();
        }
      }

      if (!mounted || token != _zapToken) return;
      _addToWatchHistory();
      if (widget.allowFavorite) unawaited(_checkIfFavorite());
    });
    _zapChain = pending;
  }

  /// VLC renderer yeni bölümde önce varsayılan sesle başlar; seçili ses
  /// farklıysa TV'ye giden akış o sesle yeniden kurulur.
  Future<void> _refreshVlcCastAudio(
    VlcPlayerController controller,
    String deviceId,
    int token,
  ) async {
    for (var i = 0; !_audioPrefApplied && i < 20; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
      if (!mounted || token != _zapToken || _controller != controller) return;
    }
    if (!_vlcCasting || _vlcCastDeviceId != deviceId) return;
    if (!_audioDiffersFromDefault) return;
    try {
      await controller.castToRenderer(deviceId);
    } catch (e) {
      Log.d('Cast', 'vlc audio refresh: $e');
    }
  }

  /// Adresin içindeki yayın kimliğini değiştirir. Zap'ta yeni istek açılmaz.
  String? _swapStreamId(String url, String fromId, String toId) {
    if (url.isEmpty || fromId.isEmpty || fromId == toId) return null;
    final pattern = RegExp('(?<=/)${RegExp.escape(fromId)}(?=\\.|/|\\?|\$)');
    final matches = pattern.allMatches(url).toList();
    if (matches.isEmpty) return null;
    final match = matches.last;
    return url.replaceRange(match.start, match.end, toId);
  }

  Future<String> _resolveZapUrl(
    LiveChannel next,
    String previousUrl,
    String previousId,
  ) async {
    if (next.streamUrl.isNotEmpty) return next.streamUrl;
    final swapped = _swapStreamId(previousUrl, previousId, next.id);
    if (swapped != null && swapped.isNotEmpty) return swapped;
    final cached = _iptvService.cachedStreamUrl(
      streamId: next.id,
      streamType: 'live',
    );
    if (cached != null && cached.isNotEmpty) return cached;
    try {
      return await _iptvService.getStreamUrl(
            streamId: next.id,
            streamType: 'live',
          ) ??
          '';
    } catch (_) {
      return '';
    }
  }

  Future<void> _zapChannel(int delta) {
    if (!_hasChannelList || _channelIndex == null || !mounted) {
      return Future<void>.value();
    }
    final nextIndex = _channelIndex! + delta;
    if (nextIndex < 0 || nextIndex >= _channels!.length) {
      return Future<void>.value();
    }

    final previousId = _activeContentId;
    final previousUrl = _activeStreamUrl.isNotEmpty
        ? _activeStreamUrl
        : (_resolvedStreamUrl ?? '');
    final next = _channels![nextIndex];
    final token = ++_zapToken;

    var url = next.streamUrl;
    if (url.isEmpty) {
      url = _swapStreamId(previousUrl, previousId, next.id) ?? '';
    }
    if (url.isEmpty) {
      url = _iptvService.cachedStreamUrl(
            streamId: next.id,
            streamType: 'live',
          ) ??
          '';
    }
    if (url.isNotEmpty) {
      _activeStreamUrl = url;
      _resolvedStreamUrl = url;
    }

    setState(() {
      _channelIndex = nextIndex;
      _activeContentId = next.id;
      _activeName = next.name;
      _activeIcon = next.icon;
      _historyId = next.historyId;
      _currentPosition = Duration.zero;
      _totalDuration = Duration.zero;
      _lastSavedPosition = null;
      _showControls = true;
      _hasError = false;
    });

    final pending = _zapChain.catchError((Object _) {}).then((_) async {
      if (!mounted || token != _zapToken) return;
      var playUrl = url;
      if (playUrl.isEmpty) {
        playUrl = await _resolveZapUrl(next, previousUrl, previousId);
      }
      if (!mounted || token != _zapToken) return;
      if (playUrl.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Kanal açılamadı')),
        );
        return;
      }
      _activeStreamUrl = playUrl;
      _resolvedStreamUrl = playUrl;

      final controller = _controller;
      if (controller != null && controller.value.isInitialized) {
        _playerEpoch++;
        try {
          _defaultAudioId = null;
          final castingOnTv = _googleCastControls;
          await controller.setMediaFromNetwork(
            playUrl,
            autoPlay: !castingOnTv,
          );
          _audioPrefApplied = false;
          _subtitlePrefApplied = false;
          if (castingOnTv) {
            await _loadOnConnectedTv(playUrl, Duration.zero);
          }
        } catch (e) {
          Log.d('DBG', 'Kanal geçişi oynatıcıda değişmedi: $e');
          if (!mounted || token != _zapToken) return;
          await _initializePlayer();
        }
      } else if (mounted && token == _zapToken) {
        await _initializePlayer();
      }

      if (!mounted || token != _zapToken) return;
      _addToWatchHistory();
      if (widget.allowFavorite) unawaited(_checkIfFavorite());
    });
    _zapChain = pending;
    return pending;
  }

  Future<void> _waitForPopupToClose() async {
    await WidgetsBinding.instance.endOfFrame;
    for (var i = 0; i < 24; i++) {
      if (!mounted) return;
      final route = ModalRoute.of(context);
      if (route == null || route.isCurrent) break;
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    await Future<void>.delayed(const Duration(milliseconds: 200));
  }

  Future<void> _onCastPressed() async {
    if (_isCasting) {
      await _stopCasting();
      return;
    }
    if (!PurchaseService.instance.proFeatures) {
      await Navigator.push<void>(
        context,
        MaterialPageRoute(builder: (context) => const PaywallScreen()),
      );
      if (!mounted || !PurchaseService.instance.proFeatures) return;
    }
    await _castToDevice();
  }

  Future<void> _castToDevice() async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Yansıtılacak yayın henüz hazır değil')),
      );
      return;
    }

    await _waitForPopupToClose();
    if (!mounted) return;

    await _syncPreferredTracks();
    if (!mounted) return;

    final relay = _tvWouldPlayOtherAudio;
    Log.d(
      'Cast',
      'audio default=$_defaultAudioId (${_audioTracks[_defaultAudioId]}) '
          'first=$_firstAudioId (${_audioTracks[_firstAudioId]}) '
          'current=$_currentAudioId (${_audioTracks[_currentAudioId]}) '
          '-> ${relay ? 'telefon üzerinden' : 'normal cast'}',
    );
    if (!CastService.instance.isSupported) {
      await _castViaPhone(controller);
      return;
    }
    if (relay) {
      final accepted = await _confirmPhoneRelay();
      if (!accepted || !mounted) return;
      await _castViaPhone(controller);
      return;
    }
    await _castDirect(controller);
  }

  /// Dosyadaki ilk ses parçası (VLC id'leri dosya sırasıyla artıyor).
  int? get _firstAudioId {
    final ids = _audioTracks.keys.where((id) => id >= 0).toList()..sort();
    return ids.isEmpty ? null : ids.first;
  }

  /// Normal Cast'te TV dosyadaki "varsayılan" işaretine bakmıyor ve alıcı
  /// gömülü ses parçalarını bildirmediği için dil sonradan değiştirilemiyor
  /// (M7 + MKV: receiver tracks yalnızca video). TV'nin ilk parçayı çaldığı
  /// varsayılıyor; seçili ses ilk parça değilse telefon üzerinden aktarılır.
  bool get _tvWouldPlayOtherAudio {
    final ids = _audioTracks.keys.where((id) => id >= 0).toList();
    if (ids.length < 2) return false;
    final current = _currentAudioId;
    if (current == null || current < 0) return false;
    return current != _firstAudioId;
  }

  /// VLC renderer için: seçili ses, VLC'nin açılışta seçtiği sesten farklı mı.
  bool get _audioDiffersFromDefault {
    final ids = _audioTracks.keys.where((id) => id >= 0).toList()..sort();
    if (ids.length < 2) return false;
    final current = _currentAudioId;
    if (current == null || current < 0) return false;
    return current != (_defaultAudioId ?? ids.first);
  }

  Future<bool> _confirmPhoneRelay() async {
    final result = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Telefon üzerinden aktarılacak'),
        content: Text(
          'Seçili ses TV’de doğrudan açılamıyor, bu yüzden görüntü TV’ye '
          'telefon üzerinden aktarılacak. Yansıtma sürerken uygulama açık kalmalı, '
          'telefonu kilitlemeyin; ekran kendiliğinden kapanmayacak.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Vazgeç'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Devam'),
          ),
        ],
      ),
    );
    return result ?? false;
  }

  /// TV yayını URL'den kendisi çeker; telefon yalnızca kumanda olur.
  Future<void> _castDirect(VlcPlayerController controller) async {
    final url = _streamUrlForStorage;
    if (url.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Yansıtılacak yayın henüz hazır değil')),
      );
      return;
    }

    final pick = await showCastDevicePicker(context);
    if (pick is! CastPickGoogleCast || !mounted) return;
    final device = pick.device;

    try {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${device.friendlyName} bağlanıyor…')),
      );

      _castContentUrl = url;
      _castSawPlaying = false;
      await CastService.instance.connectAndPlay(
        device: device,
        streamUrl: url,
        title: _activeName,
        contentType: widget.contentType,
        imageUrl: _activeIcon,
        position: _currentPosition,
      );

      try {
        await controller.pause();
      } catch (_) {}

      if (!mounted) return;
      setState(() {
        _isAirPlaying = false;
        _isCasting = true;
        _vlcCasting = false;
        _isCastPlaying = true;
        _showControls = true;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('${device.friendlyName} üzerinde oynatılıyor'),
          backgroundColor: Colors.green,
        ),
      );
    } catch (e) {
      Log.d('Cast', 'direct cast error: $e');
      try {
        await CastService.instance.disconnect();
      } catch (_) {}
      if (!mounted) return;
      setState(() => _isCasting = false);
      final viaPhone = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('TV yayını açamadı'),
          content: Text(
            '$e\n\nGörüntü telefon üzerinden aktarılarak denensin mi? '
            'Bu durumda uygulama açık kalmalı.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Vazgeç'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Telefondan aktar'),
            ),
          ],
        ),
      );
      if (viaPhone == true && mounted) {
        await _resumeLocalAudioAfterCast();
        if (mounted) await _castViaPhone(controller);
      } else if (mounted) {
        await _resumeLocalAudioAfterCast();
      }
    }
  }

  /// Bölüm/kanal değişti, TV oturumu açık: yeni yayın TV'ye yüklenir.
  Future<void> _loadOnConnectedTv(String url, Duration position) async {
    _castContentUrl = url;
    _castSawPlaying = false;
    try {
      await _controller?.pause();
    } catch (_) {}
    try {
      await CastService.instance.connectAndPlay(
        streamUrl: url,
        title: _activeName,
        contentType: widget.contentType,
        imageUrl: _activeIcon,
        position: position,
      );
    } catch (e) {
      Log.d('Cast', 'continue cast: $e');
      if (!mounted || _castContentUrl != url || !_googleCastControls) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('TV yeni yayını açamadı, telefonda devam ediliyor: $e'),
          backgroundColor: Colors.red,
        ),
      );
      await _teardownRemotePlayback();
    }
  }

  /// libvlc renderer: akış telefondan geçer, seçili ses TV'ye gider.
  Future<void> _castViaPhone(VlcPlayerController controller) async {
    final pick = await showVlcRendererPicker(context, controller);
    if (pick == null || !mounted) return;

    try {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${pick.name} bağlanıyor…')),
      );

      await controller.castToRenderer(pick.id);
      unawaited(CastService.instance.setKeepScreenOn(true));

      if (!mounted) return;
      setState(() {
        _isAirPlaying = false;
        _isCasting = true;
        _vlcCasting = true;
        _vlcCastDeviceId = pick.id;
        _vlcCastDeviceName = pick.name;
        _isCastPlaying = true;
        _showControls = true;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '${pick.name} üzerinde oynatılıyor. Ses telefonda seçili olan.',
          ),
          backgroundColor: Colors.green,
        ),
      );
    } catch (e) {
      Log.d('Cast', 'vlc cast error: $e');
      if (mounted) {
        setState(() {
          _isCasting = false;
          _vlcCasting = false;
          _vlcCastDeviceId = null;
          _vlcCastDeviceName = null;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Yansıtma başarısız: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  Future<void> _resumeLocalAudioAfterCast({Duration? resumeAt}) async {
    await CastService.instance.restoreLocalAudio();
    final controller = _controller;
    if (controller == null) return;
    final volume = _isMuted ? 0 : _currentVolume.round().clamp(0, 100);
    try {
      await controller.pause();
      await controller.setVolume(volume);
      await controller.play();
    } catch (e) {
      Log.d('Cast', 'local audio resume: $e');
      try {
        await controller.play();
      } catch (_) {}
    }
    if (resumeAt != null &&
        widget.contentType != 'live' &&
        resumeAt.inSeconds > 5) {
      await Future<void>.delayed(const Duration(milliseconds: 400));
      try {
        await _controller?.seekTo(resumeAt);
      } catch (e) {
        Log.d('Cast', 'local seek after cast: $e');
      }
    }
  }

  Future<void> _stopCasting() async {
    await _teardownRemotePlayback(showSnack: true);
  }

  Future<void> _teardownRemotePlayback({bool showSnack = false}) async {
    _stoppingCast = true;
    final wasVlcCast = _vlcCasting;
    final wasGoogleCast = _googleCastControls;
    final wasAirPlay = _isAirPlaying;
    final tvPosition = _currentPosition;
    if (wasVlcCast) {
      unawaited(CastService.instance.setKeepScreenOn(false));
      final controller = _controller;
      try {
        await controller?.castToRenderer('');
      } catch (e) {
        Log.d('Cast', 'vlc detach: $e');
      }
      try {
        await controller?.stopRendererScanning();
      } catch (_) {}
      await CastService.instance.restoreLocalAudio();
      try {
        await controller?.play();
      } catch (e) {
        Log.d('Cast', 'vlc local resume: $e');
      }
    } else if (wasGoogleCast) {
      try {
        await CastService.instance.disconnect();
      } catch (_) {}
    }
    if (!mounted) {
      _stoppingCast = false;
      return;
    }
    setState(() {
      _isAirPlaying = false;
      _isCasting = false;
      _vlcCasting = false;
      _vlcCastDeviceId = null;
      _vlcCastDeviceName = null;
      _isCastPlaying = false;
      _showControls = true;
    });
    _castContentUrl = null;
    await WidgetsBinding.instance.endOfFrame;
    if (wasAirPlay) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
      if (mounted) {
        await _initializePlayer();
      }
    } else if (wasGoogleCast && !wasVlcCast) {
      await _resumeLocalAudioAfterCast(resumeAt: tvPosition);
    } else if (!wasVlcCast) {
      try {
        await _controller?.play();
      } catch (e) {
        Log.d('Cast', 'local play after stop: $e');
      }
    }
    _stoppingCast = false;
    if (showSnack && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Yansıtma durduruldu')),
      );
    }
  }

  Future<void> _togglePlayPause() async {
    if (_googleCastControls) {
      try {
        if (_isCastPlaying) {
          await CastService.instance.pause();
          if (mounted) setState(() => _isCastPlaying = false);
        } else {
          await CastService.instance.play();
          if (mounted) setState(() => _isCastPlaying = true);
        }
      } catch (e) {
        Log.d('Cast', 'remote play/pause: $e');
      }
      _startHideControlsTimer();
      return;
    }

    if (_controller == null) return;

    if (_controller!.value.isEnded ||
        _controller!.value.playingState == PlayingState.ended ||
        _controller!.value.playingState == PlayingState.stopped) {
      try {
        await _controller!.stop();
        await _controller!.play();
        _handledEpisodeEnd = false;
      } catch (e) {
        Log.d('DBG', 'Replay hatası: $e');
        try {
          await _controller!.seekTo(Duration.zero);
          await _controller!.play();
          _handledEpisodeEnd = false;
        } catch (e2) {
          Log.d('DBG', 'Replay alternatif hatası: $e2');
          await _resumeLocalAfterCast();
        }
      }
      if (mounted) setState(() {});
      _startHideControlsTimer();
      return;
    }

    if (_controller!.value.isPlaying) {
      await _controller!.pause();
      _cancelSeekAttempts();
      if (mounted) setState(() {});
      _startHideControlsTimer();
      return;
    }

    try {
      await _controller!.play();
    } catch (e) {
      Log.d('DBG', 'Play hatası: $e');
    }

    await Future<void>.delayed(const Duration(milliseconds: 200));
    var playing = false;
    try {
      playing = await _controller?.isPlaying() ?? false;
    } catch (_) {}
    if (!playing) {
      await _resumeLocalAfterCast();
    }

    if (mounted) setState(() {});
    _startHideControlsTimer();
  }

  /// VLC gerçekten oynamaya başlayana kadar seek yapmayı beklemediğimiz için
  /// bazı yayınlar hiç 'oynuyor' sinyali üretmeyebilir; bu durumda bir süre
  /// sonra zorla tek seek dener.
  void _scheduleInitialSeekFallback(int position) {
    _initialSeekFallbackTimer?.cancel();
    _initialSeekFallbackTimer = Timer(const Duration(seconds: 6), () {
      if (!mounted || _initialSeekDone || _controller == null) return;
      final v = _controller!.value;
      if (!v.isInitialized) return;
      Log.d("DBG",
          "Debug - Resume fallback: oynuyor sinyali gelmedi, yine de seek deneniyor");
      unawaited(_performInitialSeek(position));
    });
  }

  /// Resume pozisyonuna TEK sefer, oynatıcı hazırken temiz bir seek yapar.
  /// Eski thrash'li (pause/seek/play döngüsü) yaklaşımın yerine geçer.
  Future<void> _performInitialSeek(int position) async {
    if (_initialSeekDone) return;
    _initialSeekDone = true;
    _seekAttemptsStarted = true;
    _initialSeekFallbackTimer?.cancel();

    final controller = _controller;
    if (controller == null || !mounted) return;

    try {
      final currentPos = controller.value.position.inSeconds;
      if (currentPos < position - 5) {
        Log.d("DBG", "Debug - Resume: $position sn'ye gidiliyor (şu an $currentPos)");
        await controller.seekTo(Duration(seconds: position));

        // Bazı yayınlarda ilk seek düşebilir; oynuyorsa bir kez doğrula.
        await Future.delayed(const Duration(milliseconds: 900));
        if (mounted && _controller != null) {
          final after = _controller!.value.position.inSeconds;
          if (after < position - 15) {
            Log.d("DBG", "Debug - Resume: seek tutmadı ($after), tek tekrar");
            await _controller!.seekTo(Duration(seconds: position));
          }
        }
      } else {
        Log.d("DBG", "Debug - Resume: zaten hedefte (şu an $currentPos)");
      }
    } catch (e) {
      Log.d("DBG", "Debug - Resume seek hatası: $e");
    }

    if (!mounted || _controller == null) return;
    final landedAt = _controller!.value.position.inSeconds;
    if (landedAt + 15 >= position) {
      _resumeSeekSettled = true;
    }

    // Seek, VLC'nin ses/altyazı seçimini varsayılana döndürebilir.
    _audioPrefApplied = false;
    _subtitlePrefApplied = false;
    await _syncPreferredTracks(force: true);
    _startTrackPreferenceWatcher();
  }

  void _videoListener() {
    if (!mounted) return;

    final position = _controller?.value.position;
    if (position != null) {
      setState(() {
        _currentPosition = position;
      });
    }
  }

  void _startPositionTimer() {
    _positionUpdateTimer?.cancel();
    _positionUpdateTimer = Timer.periodic(const Duration(seconds: 5), (timer) {
      if (_controller?.value.isPlaying ?? false) {
        _updateWatchPosition();
      }
    });
  }

  Future<void> _loadAudioTracks() async {
    await _syncPreferredTracks(force: true);
  }

  /// Track id'ler bölümden bölüme değişir; etiket/dil anahtar kelimesiyle eşle.
  int? _findBestTrackId(Map<int, String> tracks, String preferred) {
    final pref = preferred.trim().toLowerCase();
    if (pref.isEmpty) return null;

    for (final e in tracks.entries) {
      if (e.value.trim().toLowerCase() == pref) return e.key;
    }
    for (final e in tracks.entries) {
      final name = e.value.toLowerCase();
      if (name.contains(pref) || pref.contains(name)) return e.key;
    }

    final tokens = _languageTokens(pref);
    int? best;
    var bestScore = 0;
    for (final e in tracks.entries) {
      final name = e.value.toLowerCase();
      var score = 0;
      for (final t in tokens) {
        if (name.contains(t)) score += t.length;
      }
      if (score > bestScore) {
        bestScore = score;
        best = e.key;
      }
    }
    return bestScore > 0 ? best : null;
  }

  List<String> _languageTokens(String label) {
    final l = label.toLowerCase();
    final tokens = <String>{l};
    if (l.contains('türk') ||
        l.contains('turk') ||
        l.contains('turkish') ||
        l.contains('turc') ||
        RegExp(r'\btr\b').hasMatch(l) ||
        l.contains('[tr]') ||
        l.contains('(tr)')) {
      tokens.addAll(['türk', 'turk', 'turkish', 'turc', 'tur', 'tr']);
    }
    if (l.contains('eng') ||
        l.contains('İng') ||
        l.contains('ingiliz') ||
        l.contains('anglais')) {
      tokens.addAll(['eng', 'english', 'anglaisiliz', 'ingiliz', 'anglais', 'anglaisilizce']);
    }
    if (l.contains('fran') || l.contains('frans') || l.contains('french')) {
      tokens.addAll(['fran', 'french', 'fra', 'fr', 'français']);
    }
    if (l.contains('deu') || l.contains('ger') || l.contains('almanca')) {
      tokens.addAll(['deu', 'ger', 'german', 'almanca', 'deutsch']);
    }
    return tokens.toList();
  }

  Future<void> _setAudioTrack(int id) async {
    if (_controller == null) return;
    await _controller!.setAudioTrack(id);
    setState(() => _currentAudioId = id);
    final label = _audioTracks[id] ?? 'Parça $id';
    _preferredAudioLabel = label;
    _audioPrefApplied = true;
    await _storageService.savePreferredAudioTrack(label);
    Log.d('DBG', 'Audio preference saved: $label');
    final castDeviceId = _vlcCastDeviceId;
    if (_vlcCasting && castDeviceId != null) {
      try {
        await _controller!.castToRenderer(castDeviceId);
      } catch (e) {
        Log.d('Cast', 'vlc audio reapply: $e');
      }
    } else if (_googleCastControls) {
      unawaited(CastService.instance.applyPreferredAudioByLabel(label));
    }
    _startHideControlsTimer();
  }

  Future<void> _showAudioDialog() async {
    if (_controller != null) {
      await _syncPreferredTracks(force: true);
    }
    if (!mounted) return;
    final items = _audioTracks.isEmpty ? {-1: 'Varsayılan'} : _audioTracks;
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Ses Parçası Seç'),
        content: SizedBox(
          width: double.maxFinite,
          child: ListView(
            shrinkWrap: true,
            children: items.entries.map((e) {
              final id = e.key;
              final name = e.value;
              return ListTile(
                title: Text(name.isNotEmpty ? name : 'Parça $id'),
                trailing: id == _currentAudioId
                    ? Icon(Icons.check, color: context.accent)
                    : null,
                onTap: () {
                  _setAudioTrack(id);
                  Navigator.pop(context);
                },
              );
            }).toList(),
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    // Video kapanmadan önce son pozisyonu kaydet
    if (_controller != null &&
        _currentPosition.inSeconds > 0 &&
        !_handledEpisodeEnd) {
      _updateWatchPosition();
    }
    unawaited(CloudSyncService.instance.flush());
    _positionUpdateTimer?.cancel();
    _hideControlsTimer?.cancel();
    _trackPrefTimer?.cancel();
    _initialSeekFallbackTimer?.cancel();
    _playbackWatch?.cancel();
    _castSessionSub?.cancel();
    _castMediaSub?.cancel();
    _castPositionSub?.cancel();
    if (_vlcCasting) {
      unawaited(CastService.instance.setKeepScreenOn(false));
      final controller = _controller;
      if (controller != null) {
        unawaited(controller.castToRenderer(''));
      }
    } else if (CastService.instance.isConnected) {
      unawaited(CastService.instance.disconnect());
    } else {
      unawaited(CastService.instance.stopDiscovery());
    }
    final closing = _controller;
    _controller = null;
    if (closing != null) {
      unawaited(Future<void>(() async {
        try {
          await closing.dispose();
        } catch (e) {
          Log.d('DBG', 'player dispose: $e');
        }
      }));
    }

    _restoreExitOrientations();
    _restorePlayerSystemUi();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      onPopInvoked: (didPop) async {
        if (CastService.instance.isConnected) {
          await CastService.instance.disconnect();
        }
        if (_controller != null) {
          try {
            await _controller!.stop();
          } catch (_) {}
        }

        _restoreExitOrientations();
        _restorePlayerSystemUi();
      },
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: _playerOverlayStyle,
        child: Scaffold(
          backgroundColor: Colors.black,
          body: Builder(
            builder: (context) {
              _syncPlayerSystemUi(MediaQuery.orientationOf(context));
              return _buildBody();
            },
          ),
        ),
      ),
    );
  }

  Widget _buildBody() {
    if (_isLoading) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const BrandPulseLogo(size: 72),
            const SizedBox(height: 16),
            Text(
              _loadingLabel,
              style: const TextStyle(color: Colors.white),
            ),
          ],
        ),
      );
    }

    if (_hasError) {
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
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: Text(
                _errorMessage,
                style: const TextStyle(color: Colors.white),
                textAlign: TextAlign.center,
              ),
            ),
            const SizedBox(height: 24),
            ElevatedButton(
              onPressed: _initializePlayer,
              style: ElevatedButton.styleFrom(
                backgroundColor: context.accent,
                padding:
                    const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
              ),
              child: const Text('Tekrar Dene'),
            ),
            const SizedBox(height: 12),
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text(
                'Geri Dön',
                style: TextStyle(color: Colors.white),
              ),
            ),
          ],
        ),
      );
    }

    if (_controller == null) {
      return const Center(
        child: Text(
          'Video oynatıcı hazırlanamadı',
          style: TextStyle(color: Colors.white),
        ),
      );
    }

    return Stack(
      children: [
        Center(
          child: VlcPlayer(
            controller: _controller!,
            aspectRatio: 16 / 9,
            placeholder: const Center(
              child: BrandPulseLogo(size: 64),
            ),
          ),
        ),

        if (_hasPicture)
          _buildControls()
        else
          Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const BrandPulseLogo(size: 72),
                const SizedBox(height: 16),
                Text(
                  _loadingLabel,
                  style: const TextStyle(color: Colors.white),
                ),
              ],
            ),
          ),

        if (_isCasting)
          Positioned(
            left: 16,
            right: 16,
            top: 72,
            child: SafeArea(
              child: Material(
                color: const Color(0xFF1565C0).withValues(alpha: 0.92),
                borderRadius: BorderRadius.circular(8),
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  child: Row(
                    children: [
                      Icon(
                        _isAirPlaying
                            ? Icons.airplay
                            : Icons.cast_connected,
                        color: Colors.white,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          _vlcCasting
                              ? 'TV’ye yansıtılıyor · ses telefondan'
                              : 'TV’ye yansıtılıyor',
                          style: const TextStyle(color: Colors.white),
                        ),
                      ),
                      TextButton(
                        onPressed: _stopCasting,
                        child: const Text(
                          'Durdur',
                          style: TextStyle(color: Colors.white),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),

        if (_showNextEpisodeCta && _hasNextEpisode && !_isAirPlaying)
          Positioned(
            right: 16 + MediaQuery.viewPaddingOf(context).right,
            bottom: 88 + MediaQuery.viewPaddingOf(context).bottom,
            child: ElevatedButton.icon(
              onPressed: () => _playAdjacentEpisode(1),
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.green,
                foregroundColor: Colors.white,
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
              icon: const Icon(Icons.skip_next),
              label: const Text('Sonraki Bölüm'),
            ),
          ),
      ],
    );
  }

  Widget _buildControls() {
    if (!_showControls) {
      return GestureDetector(
        onTap: _toggleControls,
        behavior: HitTestBehavior.opaque,
        child: Container(
          color: Colors.transparent,
        ),
      );
    }

    final orientation = MediaQuery.orientationOf(context);
    final viewPadding = MediaQuery.viewPaddingOf(context);

    const double iconSize = 48;
    const double playIconSize = 64;
    const double spacing = 32;

    return GestureDetector(
      onTap: _toggleControls,
      behavior: HitTestBehavior.opaque,
      child: Container(
        color: Colors.black38,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Container(
              width: double.infinity,
              color: Colors.black54,
              padding: EdgeInsets.fromLTRB(
                8 + viewPadding.left,
                viewPadding.top + 4,
                8 + viewPadding.right,
                4,
              ),
              child: orientation == Orientation.portrait
                  ? _buildPortraitTopControls()
                  : _buildLandscapeTopControls(),
            ),

            // Orta alan - İleri/geri sarma + önceki/sonraki bölüm
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (!_hasChannelList &&
                        _playlist != null &&
                        _playlistIndex != null) ...[
                      IconButton(
                        iconSize: iconSize,
                        icon: Icon(
                          Icons.skip_previous,
                          color: _hasPreviousEpisode
                              ? Colors.white
                              : Colors.white38,
                        ),
                        onPressed: _hasPreviousEpisode
                            ? () => _playAdjacentEpisode(-1)
                            : null,
                        tooltip: 'Önceki Bölüm',
                      ),
                      const SizedBox(width: spacing / 2),
                    ],
                    if (_hasChannelList) ...[
                      IconButton(
                        iconSize: iconSize,
                        icon: Icon(
                          Icons.skip_previous,
                          color: _hasPreviousChannel
                              ? Colors.white
                              : Colors.white38,
                        ),
                        onPressed: _hasPreviousChannel
                            ? () => _zapChannel(-1)
                            : null,
                        tooltip: 'Önceki kanal',
                      ),
                    ] else
                      IconButton(
                        iconSize: iconSize,
                        icon: const Icon(Icons.replay_10, color: Colors.white),
                        onPressed: _seekBackward,
                      ),
                    const SizedBox(width: spacing),
                    IconButton(
                      iconSize: playIconSize,
                      icon: Icon(
                        _isRemotePlaying
                            ? Icons.pause_circle_filled
                            : (_controller != null &&
                                    _controller!.value.isEnded &&
                                    !_isCasting
                                ? Icons.replay_circle_filled
                                : Icons.play_circle_filled),
                        color: Colors.white,
                      ),
                      onPressed: _togglePlayPause,
                    ),
                    const SizedBox(width: spacing),
                    if (_hasChannelList)
                      IconButton(
                        iconSize: iconSize,
                        icon: Icon(
                          Icons.skip_next,
                          color:
                              _hasNextChannel ? Colors.white : Colors.white38,
                        ),
                        onPressed:
                            _hasNextChannel ? () => _zapChannel(1) : null,
                        tooltip: 'Sonraki kanal',
                      )
                    else
                      IconButton(
                        iconSize: iconSize,
                        icon: const Icon(Icons.forward_10, color: Colors.white),
                        onPressed: _seekForward,
                      ),
                    if (!_hasChannelList && _hasNextEpisode) ...[
                      const SizedBox(width: spacing / 2),
                      IconButton(
                        iconSize: iconSize,
                        icon:
                            const Icon(Icons.skip_next, color: Colors.white),
                        onPressed: () => _playAdjacentEpisode(1),
                        tooltip: 'Sonraki Bölüm',
                      ),
                    ],
                  ],
                ),
              ),
            ),

            _buildBottomScrubber(viewPadding),
          ],
        ),
      ),
    );
  }

  /// İlerleme çubuğu sistem alanının üstünde; koyu zemin Android tuşlarının
  /// ve iOS home çizgisinin arkasına uzanır, ayrı bir şerit gibi durmaz.
  Widget _buildBottomScrubber(EdgeInsets viewPadding) {
    final bottomGap = viewPadding.bottom > 0 ? viewPadding.bottom : 12.0;
    return Container(
      width: double.infinity,
      color: Colors.black87,
      padding: EdgeInsets.fromLTRB(
        12 + viewPadding.left,
        4,
        12 + viewPadding.right,
        bottomGap,
      ),
      child: SliderTheme(
        data: SliderTheme.of(context).copyWith(
          trackHeight: 3,
          thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
          overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
          activeTrackColor: Colors.white,
          inactiveTrackColor: Colors.white24,
          thumbColor: Colors.white,
          overlayColor: Colors.white24,
        ),
        child: Row(
          children: [
            Text(
              _formatDuration(_currentPosition),
              style: const TextStyle(
                color: Colors.white,
                fontSize: 12,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
            Expanded(
              child: Slider(
                value: _currentPosition.inSeconds.toDouble() >= 0 &&
                        _totalDuration.inSeconds > 0 &&
                        _currentPosition.inSeconds <=
                            _totalDuration.inSeconds
                    ? _currentPosition.inSeconds.toDouble()
                    : 0.0,
                min: 0,
                max: _totalDuration.inSeconds.toDouble() > 0
                    ? _totalDuration.inSeconds.toDouble()
                    : 1,
                onChanged: (value) {
                  final target = Duration(seconds: value.toInt());
                  setState(() => _currentPosition = target);
                  if (_googleCastControls) {
                    CastService.instance.seekTo(target);
                  } else {
                    _controller?.seekTo(target);
                  }
                  _startHideControlsTimer();
                },
                onChangeStart: (value) {
                  setState(() {
                    _isDraggingProgress = true;
                  });
                },
                onChangeEnd: (value) {
                  setState(() {
                    _isDraggingProgress = false;
                  });
                  _startHideControlsTimer();
                },
              ),
            ),
            Text(
              _formatDuration(_totalDuration),
              style: const TextStyle(
                color: Colors.white,
                fontSize: 12,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
      ),
    );
  }

  // Dikey mod için üst kontroller
  Widget _buildPortraitTopControls() {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        // Geri butonu - sol tarafta
        IconButton(
          icon: const Icon(Icons.arrow_back, color: Colors.white),
          onPressed: () {
            // Video ekranından çıkarken normal ekran modunu geri yükle
            SystemChrome.setPreferredOrientations([
              DeviceOrientation.portraitUp,
              DeviceOrientation.portraitDown,
              DeviceOrientation.landscapeLeft,
              DeviceOrientation.landscapeRight,
            ]);

            Navigator.pop(context);
          },
        ),

        // İçerik başlığı - ortada
        Expanded(
          child: Text(
            _activeName,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 16,
            ),
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),

        // 3-nokta menü butonu - sağda
        PopupMenuButton<String>(
          icon: const Icon(Icons.more_vert, color: Colors.white),
          onSelected: _handleMenuSelection,
          itemBuilder: (context) => [
            PopupMenuItem(
              value: 'favorite',
              enabled: widget.allowFavorite,
              child: Row(
                children: [
                  Icon(
                    _isFavorite ? Icons.favorite : Icons.favorite_border,
                    color: widget.allowFavorite
                        ? (_isFavorite ? Colors.red : null)
                        : Colors.white38,
                    size: 20,
                  ),
                  const SizedBox(width: 10),
                  Text(
                    _isFavorite ? 'Favorilerden Çıkar' : 'Favorilere Ekle',
                    style: TextStyle(
                      color: widget.allowFavorite ? null : Colors.white38,
                    ),
                  ),
                ],
              ),
            ),
            PopupMenuItem(
              value: 'audio',
              child: Row(
                children: [
                  Icon(Icons.volume_up, size: 20),
                  const SizedBox(width: 10),
                  Text('Ses Parçası'),
                ],
              ),
            ),
            PopupMenuItem(
              value: 'subtitles',
              child: Row(
                children: [
                  Icon(Icons.subtitles, size: 20),
                  SizedBox(width: 10),
                  Text('Altyazı'),
                ],
              ),
            ),
            PopupMenuItem(
              value: 'cast',
              child: Row(
                children: [
                  Icon(
                    _isCasting ? Icons.cast_connected : Icons.cast,
                    size: 20,
                    color: _isCasting ? context.accent : null,
                  ),
                  const SizedBox(width: 10),
                  Text(_isCasting ? 'Yansıtmayı Durdur' : 'TV’ye Yansıt'),
                ],
              ),
            ),
            PopupMenuItem(
              value: 'fullscreen',
              child: Row(
                children: [
                  Icon(
                    _isFullScreen ? Icons.fullscreen_exit : Icons.fullscreen,
                    size: 20,
                  ),
                  const SizedBox(width: 10),
                  Text(_isFullScreen ? 'Tam Ekrandan Çık' : 'Tam Ekran'),
                ],
              ),
            ),
          ],
        ),
      ],
    );
  }

  // Yatay mod için üst kontroller
  Widget _buildLandscapeTopControls() {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        // Geri butonu - sol tarafta
        IconButton(
          icon: const Icon(Icons.arrow_back, color: Colors.white),
          onPressed: () {
            // Video ekranından çıkarken normal ekran modunu geri yükle
            SystemChrome.setPreferredOrientations([
              DeviceOrientation.portraitUp,
              DeviceOrientation.portraitDown,
              DeviceOrientation.landscapeLeft,
              DeviceOrientation.landscapeRight,
            ]);

            Navigator.pop(context);
          },
        ),

        // İçerik başlığı - ortada
        Expanded(
          child: Text(
            _activeName,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 16,
            ),
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),

        // Sağ taraftaki kontrol butonları
        Row(
          children: [
            // Favori butonu
            IconButton(
              icon: Icon(
                _isFavorite ? Icons.favorite : Icons.favorite_border,
                color: !widget.allowFavorite
                    ? Colors.white38
                    : (_isFavorite ? Colors.red : Colors.white),
              ),
              onPressed: widget.allowFavorite ? _toggleFavorite : null,
            ),
            IconButton(
                icon: Icon(
                  _isCasting ? Icons.cast_connected : Icons.cast,
                  color: _isCasting ? context.accent : Colors.white,
                ),
                tooltip: _isCasting ? 'Yansıtmayı Durdur' : 'TV’ye Yansıt',
                onPressed: _onCastPressed,
              ),
            // Altyazı butonu (dinamik liste)
            IconButton(
              icon: const Icon(Icons.subtitles, color: Colors.white),
              onPressed: _showSubtitlesDialog,
            ),
            // Ses butonu
            IconButton(
              icon: const Icon(Icons.volume_up, color: Colors.white),
              onPressed: _showAudioDialog,
            ),
            // Ekran döndürme kilidi ikonuna geçtik
            IconButton(
              iconSize: 24,
              icon: Icon(
                _isFullScreen
                    ? Icons.screen_lock_rotation
                    : Icons.screen_rotation,
                color: Colors.white,
              ),
              onPressed: () {
                // Döndürme kilidini değiştir ve UI'yı güncelle
                setState(() {
                  _isFullScreen = !_isFullScreen;
                });

                // Ekran yönlendirmesini ayarla
                if (_isFullScreen) {
                  SystemChrome.setPreferredOrientations([
                    DeviceOrientation.landscapeLeft,
                    DeviceOrientation.landscapeRight,
                  ]);
                } else {
                  SystemChrome.setPreferredOrientations([
                    DeviceOrientation.portraitUp,
                    DeviceOrientation.portraitDown,
                    DeviceOrientation.landscapeLeft,
                    DeviceOrientation.landscapeRight,
                  ]);
                }

                _startHideControlsTimer();
              },
            ),
          ],
        ),
      ],
    );
  }

  // PopupMenu seçimlerini işle
  Future<void> _handleMenuSelection(String value) async {
    switch (value) {
      case 'favorite':
        if (widget.allowFavorite) _toggleFavorite();
        break;
      case 'audio':
        _showAudioDialog();
        break;
      case 'subtitles':
        _showSubtitlesDialog();
        break;
      case 'cast':
        await _onCastPressed();
        break;
      case 'fullscreen':
        setState(() {
          _isFullScreen = !_isFullScreen;
        });
        _applyPlayerOrientations();
        break;
    }
    _startHideControlsTimer();
  }

  // Altyazı seçim diyaloğunu göster
  Future<void> _showSubtitlesDialog() async {
    if (_controller != null) {
      await _syncPreferredTracks(force: true);
    }
    if (!mounted) return;

    final items = {
      -1: 'Kapalı',
      ..._availableSubtitles,
    };
    Log.d("DBG", 'Subtitles dialog: $items current=$_currentSubtitleId pref=$_preferredSubtitleLabel');
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Altyazı Seç'),
        content: SizedBox(
          width: double.maxFinite,
          child: ListView(
            shrinkWrap: true,
            children: items.entries.map((entry) {
              final id = entry.key;
              final name = entry.value;
              return ListTile(
                title: Text(name.isNotEmpty ? name : 'Altyazı $id'),
                trailing: id == _currentSubtitleId
                    ? Icon(Icons.check, color: context.accent)
                    : null,
                onTap: () {
                  _setSubtitle(id);
                  Navigator.pop(context);
                },
              );
            }).toList(),
          ),
        ),
      ),
    );
  }

  String _formatDuration(Duration duration) {
    String twoDigits(int n) => n.toString().padLeft(2, '0');
    final hours = twoDigits(duration.inHours);
    final minutes = twoDigits(duration.inMinutes.remainder(60));
    final seconds = twoDigits(duration.inSeconds.remainder(60));

    return duration.inHours > 0
        ? '$hours:$minutes:$seconds'
        : '$minutes:$seconds';
  }
}
