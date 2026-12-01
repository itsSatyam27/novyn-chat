import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:provider/provider.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'services/firebase_configuration.dart';
import 'services/auth_service.dart';
import 'services/settings_service.dart';
import 'services/settings_cloud_sync_service.dart';
import 'services/friend_service.dart';
import 'services/socket_service.dart';
import 'services/notification_service.dart';
import 'services/app_update_service.dart';
import 'services/api_service.dart';
import 'services/sync_service.dart';
import 'services/haptic_service.dart';
import 'models/chat_models.dart';
import 'models/user_model.dart';
import 'theme/novyn_theme.dart';
import 'screens/splash/splash_screen.dart';
import 'widgets/app_lock_wrapper.dart';
import 'widgets/novyn_chat_wallpaper.dart';
import 'widgets/game_invitation_overlay.dart';
import 'services/call_overlay_service.dart';
import 'services/profile_deep_link_service.dart';
import 'services/incoming_share_service.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'l10n/app_localizations.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  unawaited(ProfileDeepLinkService.initialize());

  // WorkManager performs periodic update checks, but its plugin setup is
  // not required for the first frame. Initialize it after runApp below.
  // Capture uncaught framework and asynchronous Dart errors from devices that
  // may exercise different Android/plugin code paths. Keep diagnostics in the
  // platform log instead of allowing an unhandled Dart exception to terminate
  // the app process without context.
  FlutterError.onError = (details) {
    FlutterError.presentError(details);
    debugPrint('[NovynFlutterError] ${details.exception}');
    debugPrintStack(stackTrace: details.stack);
  };
  PlatformDispatcher.instance.onError = (error, stackTrace) {
    debugPrint('[NovynAsyncError] $error');
    debugPrintStack(stackTrace: stackTrace);
    return true;
  };

  await Firebase.initializeApp(
    options: FirebaseConfiguration.options,
  );

  // Register background message handler BEFORE runApp
  FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);

  final settings = SettingsService();
  await settings.load();

  // Initialize haptics with user settings
  HapticService.init(settings);
  // Initialize Hive first (required for adapters)
  await Hive.initFlutter();

  // Register Hive adapters
  Hive.registerAdapter(ChatAdapter());
  Hive.registerAdapter(MessageAdapter());
  Hive.registerAdapter(UserModelAdapter());

  // Keep first-frame startup lean. Hybrid DB, drafts and avatar cache all
  // initialize lazily when their first screen/service actually needs them.
  // AuthService restores the secure session after runApp, while the splash
  // remains visible; this avoids hiding the splash behind disk I/O.
  final incomingShareService = IncomingShareService();
  runApp(NovynApp(
    settings: settings,
    incomingShareService: incomingShareService,
  ));
  unawaited(incomingShareService.initialize());

  // Schedule periodic update checks only after Flutter has rendered the
  // first frame; WorkManager setup must not delay the branded splash.
  WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!Platform.isAndroid) return;
    unawaited(() async {
      try {
        await AppUpdateService.initializeBackgroundChecks();
      } catch (error) {
        debugPrint('[NovynUpdates] Background scheduler setup failed: $error');
      }
    }());
  });

  // Warm the backend without blocking the first frame or session restoration.
  unawaited(ApiService.ping());
}

class NovynApp extends StatelessWidget {
  static final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();
  final SettingsService settings;
  final IncomingShareService incomingShareService;
  const NovynApp({
    super.key,
    required this.settings,
    required this.incomingShareService,
  });

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider<SettingsService>.value(value: settings),
        ChangeNotifierProvider<IncomingShareService>.value(value: incomingShareService),
        ChangeNotifierProvider<SocketService>(create: (ctx) {
          final socket = SocketService(
            initialStealthModeEnabled: ctx.read<SettingsService>().stealthModeEnabled,
          );
          // Connect once auth is ready via post-frame callback
          return socket;
        }),
        Provider<SettingsCloudSyncService>(
          create: (ctx) => SettingsCloudSyncService(
            ctx.read<SettingsService>(),
          ),
          dispose: (_, service) => service.dispose(),
        ),
        ChangeNotifierProvider<AuthService>(create: (ctx) {
          final socket = ctx.read<SocketService>();
          final preferences = ctx.read<SettingsService>();
          final auth = AuthService(
            savePresence: socket.updatePresence,
            presencePolicy: preferences.smartPresencePolicyFor,
            savePresencePolicy: (mode, policy) async {
              final result = await socket.updateAccountSettings({
                ...SettingsService.smartPresenceServerFields(policy),
                'presenceMode': mode,
              });
              if (result['ok'] != true) {
                throw StateError(
                  result['message']?.toString() ?? 'The Smart Presence policy could not be saved.');
              }
              await preferences.applySmartPresenceLocalPolicy(mode, policy: policy);
            },
            savePassword: socket.changePassword,
            clearNotificationsToken: NotificationService.clearToken,
            onAccountReset: () async { socket.disconnect(); },
            onSessionRefreshed: socket.reconnectWithCurrentSession,
          );
          socket.restoreSessionForRecovery =
              auth.restoreSessionForSocketRecovery;
          socket.onProfileData = auth.applyProfileUpdate;
          auth.addListener(() {
            final signedInUser = auth.user;
            final cloudSettings = ctx.read<SettingsCloudSyncService>();
            if (signedInUser == null) {
              cloudSettings.stop();
            } else {
              unawaited(cloudSettings.startForAccount(signedInUser.username));
            }

            final mode = signedInUser?.presenceMode;
            // updateStatus publishes an optimistic profile while the backend
            // acknowledgement is pending. Do not apply that mode's local
            // notification/privacy policy until the server confirms it.
            if (mode == null || auth.updatingPresence) return;
            final normalized = SettingsService.normalizeSmartPresenceMode(mode);
            if (preferences.activeSmartPresenceMode != normalized) {
              unawaited(preferences.applySmartPresenceLocalPolicy(normalized));
            }
          });
          // Respect the active mode's saved notification, sound and vibration policy.
          // Settings are loaded before runApp and provided above AuthService.
          socket.notificationsMuted = ([String? sender]) {
            final preferences = ctx.read<SettingsService>();
            final favorite = sender != null && preferences.favoriteChatIds
                .contains(sender.trim().toLowerCase());
            return !preferences.notificationsOn ||
                !preferences.inAppSounds ||
                !preferences.notificationPreference('notificationSoundEnabled') ||
                (preferences.doNotDisturbEnabled && !favorite);
          };
          socket.notificationsVibrate = ([String? sender]) async {
            final preferences = ctx.read<SettingsService>();
            final favorite = sender != null && preferences.favoriteChatIds
                .contains(sender.trim().toLowerCase());
            if (preferences.notificationsOn &&
                preferences.inAppVibration &&
                preferences.notificationPreference('notificationVibrationEnabled') &&
                (!preferences.doNotDisturbEnabled || favorite)) {
              await HapticService.vibrateNotification();
            }
          };
          socket.notificationTone = () =>
              ctx.read<SettingsService>().notificationTone;
          socket.messageSoundVolume = () =>
              ctx.read<SettingsService>().messageVolume;
          return auth;
        }),
        Provider<FriendService>(
          create: (ctx) => FriendService(ctx.read<SocketService>()),
          dispose: (_, service) => service.dispose(),
        ),
        ChangeNotifierProvider<SyncService>(create: (_) => SyncService()),
      ],
      child: Consumer<SettingsService>(
        builder: (context, s, _) {
          return MaterialApp(
            navigatorKey: NovynApp.navigatorKey,
            title: 'Novyn',
            debugShowCheckedModeBanner: false,
            theme: NovynTheme.lightTheme(accent: s.accentColorEnabled ? Color(s.accentColorValue) : NovynTheme.indigo, highContrast: s.highContrast),
            darkTheme: NovynTheme.darkTheme(accent: s.accentColorEnabled ? Color(s.accentColorValue) : NovynTheme.indigo, highContrast: s.highContrast),
            themeMode: s.themeMode,
            locale: Locale(s.language),
            localizationsDelegates: const [
              AppLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            supportedLocales: const [
              Locale('en'),
              Locale('hi'),
              Locale('mr'),
              Locale('bn'),
              Locale('ta'),
              Locale('te'),
              Locale('es'),
              Locale('fr'),
              Locale('de'),
              Locale('it'),
              Locale('ja'),
              Locale('ko'),
              Locale('ru'),
            ],
            builder: (context, child) {
              final systemMediaQuery = MediaQuery.of(context);
              final systemTextScale = systemMediaQuery.textScaler.scale(1.0);
              return MediaQuery(
                data: systemMediaQuery.copyWith(
                  textScaler: TextScaler.linear(systemTextScale * s.fontSize),
                  disableAnimations: s.reduceMotion,
                ),
                child: SessionLifecycleGuard(
                  child: AppLockWrapper(
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        Positioned.fill(
                          child: NovynChatWallpaper(
                            child: const SizedBox.expand(),
                          ),
                        ),
                        child!,
                        GameInvitationOverlay(
                          navigatorKey: NovynApp.navigatorKey,
                        ),
                        ValueListenableBuilder<Widget?>(
                          valueListenable: CallOverlayService.miniCall,
                          builder: (context, miniCall, _) =>
                              miniCall ?? const SizedBox.shrink(),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
            home: const SplashScreen(),
          );
        },
      ),
    );
  }
}


class SessionLifecycleGuard extends StatefulWidget {
  const SessionLifecycleGuard({super.key, required this.child});
  final Widget child;

  @override
  State<SessionLifecycleGuard> createState() => _SessionLifecycleGuardState();
}

class _SessionLifecycleGuardState extends State<SessionLifecycleGuard>
    with WidgetsBindingObserver {
  static const _autoAwayDelay = Duration(minutes: 5);
  Timer? _autoAwayTimer;
  bool _setAwayAutomatically = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  void _scheduleAutoAway() {
    _autoAwayTimer?.cancel();
    final auth = context.read<AuthService>();
    // Auto-Away must never overwrite a user-selected Busy, Invisible or Away mode.
    if (auth.user?.presenceMode != 'online') return;

    _autoAwayTimer = Timer(_autoAwayDelay, () async {
      if (!mounted) return;
      final currentAuth = context.read<AuthService>();
      // Re-check before changing presence in case the user changed it elsewhere.
      if (currentAuth.user?.presenceMode != 'online') return;
      try {
        await currentAuth.updateStatus('away');
        _setAwayAutomatically = true;
      } catch (error) {
        debugPrint('[NovynPresence] Auto-Away update failed: $error');
      }
    });
  }

  Future<void> _restoreSessionAndResumeSocket() async {
    // Validate/refresh credentials before allowing the foreground socket to
    // reuse them. MainScreen shares this in-flight check via AuthService.
    await context.read<AuthService>().restoreSessionOnResume();
    if (!mounted) return;
    context.read<SocketService>().setAppForeground(true);
    await _restoreOnlineAfterAutoAway();
  }

  Future<void> _restoreOnlineAfterAutoAway() async {
    if (!_setAwayAutomatically) return;
    _setAwayAutomatically = false;
    final auth = context.read<AuthService>();
    // Restore only if the status is still Away; never override a newer manual choice.
    if (auth.user?.presenceMode != 'away') return;
    try {
      await auth.updateStatus('online');
    } catch (error) {
      debugPrint('[NovynPresence] Could not restore Online after Auto-Away: $error');
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _autoAwayTimer?.cancel();
      unawaited(_restoreSessionAndResumeSocket());
    } else if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      context.read<SocketService>().setAppForeground(false);
      if (state == AppLifecycleState.paused ||
          state == AppLifecycleState.detached) {
        _scheduleAutoAway();
      }
    }
  }

  @override
  void dispose() {
    _autoAwayTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
