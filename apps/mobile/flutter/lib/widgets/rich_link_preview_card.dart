import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/api_service.dart';
import 'package:novyn/widgets/novyn_icon.dart';

/// Shared Open Graph card used by the incoming-share picker and chat bubbles.
/// Metadata is fetched by Novyn's authenticated, SSRF-protected API endpoint.
class RichLinkPreviewCard extends StatelessWidget {
  const RichLinkPreviewCard({
    super.key,
    required this.url,
    this.maxWidth = 320,
    this.imageHeight = 156,
    this.margin = const EdgeInsets.only(top: 8),
    this.fallbackTitle,
    this.fallbackSiteName,
  });

  final String url;
  final double maxWidth;
  final double imageHeight;
  final EdgeInsetsGeometry margin;
  final String? fallbackTitle;
  final String? fallbackSiteName;

  static final Map<String, Future<Map<String, dynamic>?>> _cache = {};

  static Future<Map<String, dynamic>?> _load(String url) =>
      _cache.putIfAbsent(url, () => ApiService.getLinkPreview(url));

  String _domain(Map<String, dynamic>? data) {
    final supplied = data?['domain']?.toString().trim() ?? '';
    if (supplied.isNotEmpty) {
      return supplied.replaceFirst(RegExp(r'^www\.'), '');
    }
    final uri = Uri.tryParse(url);
    return (uri?.host ?? url).replaceFirst(RegExp(r'^www\.'), '');
  }

  Future<void> _open() async {
    final uri = Uri.tryParse(url);
    if (uri == null || !['http', 'https'].contains(uri.scheme)) return;
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  Widget _image(
    BuildContext context,
    String imageUrl,
    ColorScheme scheme,
  ) {
    final devicePixelRatio = MediaQuery.devicePixelRatioOf(context);
    return Image.network(
      imageUrl,
      width: double.infinity,
      height: imageHeight,
      cacheWidth: (maxWidth * devicePixelRatio).round(),
      cacheHeight: (imageHeight * devicePixelRatio).round(),
      fit: BoxFit.cover,
      frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
        if (wasSynchronouslyLoaded || frame != null) {
          return AnimatedOpacity(
            opacity: 1,
            duration: const Duration(milliseconds: 220),
            child: child,
          );
        }
        return Container(
          height: imageHeight,
          color: scheme.surfaceContainerHighest,
          alignment: Alignment.center,
          child: NovynIcon(
            Icons.image_outlined,
            color: scheme.onSurfaceVariant.withValues(alpha: .55),
            size: 28,
          ),
        );
      },
      errorBuilder: (_, __, ___) => const SizedBox.shrink(),
    );
  }

  Widget _loading(ColorScheme scheme) {
    return Container(
      width: double.infinity,
      constraints: BoxConstraints(maxWidth: maxWidth),
      margin: margin,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: .48),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: scheme.outlineVariant.withValues(alpha: .6),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            height: imageHeight,
            width: double.infinity,
            color: scheme.primary.withValues(alpha: .07),
            alignment: Alignment.center,
            child: SizedBox(
              width: 24,
              height: 24,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: scheme.primary.withValues(alpha: .75),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(13),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 86,
                  height: 9,
                  decoration: BoxDecoration(
                    color: scheme.onSurface.withValues(alpha: .10),
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
                const SizedBox(height: 9),
                Container(
                  width: double.infinity,
                  height: 13,
                  decoration: BoxDecoration(
                    color: scheme.onSurface.withValues(alpha: .10),
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
                const SizedBox(height: 7),
                Container(
                  width: maxWidth * .58,
                  height: 10,
                  decoration: BoxDecoration(
                    color: scheme.onSurface.withValues(alpha: .07),
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _card(
    BuildContext context,
    ColorScheme scheme,
    Map<String, dynamic>? data,
  ) {
    final domain = _domain(data);
    final title = data?['title']?.toString().trim() ?? '';
    final description = data?['description']?.toString().trim() ?? '';
    final siteName = data?['siteName']?.toString().trim() ?? '';
    final imageUrl = data?['image']?.toString().trim() ?? '';
    final fallbackTitle = this.fallbackTitle?.trim() ?? '';
    final fallbackSiteName = this.fallbackSiteName?.trim() ?? '';
    final displayTitle = title.isNotEmpty
        ? title
        : fallbackTitle.isNotEmpty
            ? fallbackTitle
            : (siteName.isNotEmpty ? siteName : domain);
    final displaySite = siteName.isNotEmpty
        ? siteName
        : fallbackSiteName.isNotEmpty
            ? fallbackSiteName
            : domain;

    return Container(
      width: double.infinity,
      constraints: BoxConstraints(maxWidth: maxWidth),
      margin: margin,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: .42),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: scheme.outlineVariant.withValues(alpha: .72),
        ),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: _open,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (imageUrl.isNotEmpty) _image(context, imageUrl, scheme),
              Padding(
                padding: const EdgeInsets.fromLTRB(13, 11, 13, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        NovynIcon(
                          Icons.language_rounded,
                          size: 14,
                          color: scheme.primary,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            displaySite,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: scheme.primary,
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              letterSpacing: .2,
                            ),
                          ),
                        ),
                        NovynIcon(
                          Icons.open_in_new_rounded,
                          size: 13,
                          color: scheme.onSurfaceVariant,
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      displayTitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: scheme.onSurface,
                        fontSize: 14,
                        height: 1.28,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (description.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        description,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: scheme.onSurfaceVariant,
                          fontSize: 12,
                          height: 1.32,
                        ),
                      ),
                    ],
                    if (data == null) ...[
                      const SizedBox(height: 4),
                      Text(
                        'Preview unavailable · Tap to open link',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: scheme.onSurfaceVariant,
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final future = _load(url);
    return FutureBuilder<Map<String, dynamic>?>(
      future: future,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return _loading(scheme);
        }
        return _card(context, scheme, snapshot.data);
      },
    );
  }
}
