# Novyn app icon assets

- `app_icon.png`: 1024×1024 master icon used for app launchers and branded screens.
- `app_icon_foreground.png`: transparent Android adaptive icon foreground.
- `app_icon_background.png`: Android adaptive icon background.
- `novyn-badge.png`: compatibility copy of the current heart-mark app icon.
- Android system notifications use the monochrome `novyn_heart_icon` vector so the same double-heart mark appears in alerts and foreground-service notifications.

To regenerate Android, iOS, web, Windows, and macOS launcher assets after changing these files, run `dart run flutter_launcher_icons` from `apps/mobile/flutter`.