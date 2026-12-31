import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:novyn/widgets/novyn_alert.dart';

import '../../../services/api_service.dart';
import '../../../theme/novyn_theme.dart';
import 'package:novyn/widgets/novyn_icon.dart';

class _FeedbackCategoryGlyph extends StatelessWidget {
  const _FeedbackCategoryGlyph({
    required this.kind,
    required this.color,
    this.size = 20,
  });

  final _FeedbackGlyphKind kind;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) => CustomPaint(
        size: Size.square(size),
        painter: _FeedbackCategoryGlyphPainter(kind, color),
      );
}

class _FeedbackCategoryGlyphPainter extends CustomPainter {
  const _FeedbackCategoryGlyphPainter(this.kind, this.color);

  final _FeedbackGlyphKind kind;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 24, size.height / 24);

    final line = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.9
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    switch (kind) {
      case _FeedbackGlyphKind.general:
        final bubble = RRect.fromRectAndRadius(
          const Rect.fromLTRB(3.5, 4.5, 20.5, 17),
          const Radius.circular(2),
        );
        canvas.drawRRect(bubble, line);
        canvas.drawPath(
          Path()
            ..moveTo(7, 17)
            ..lineTo(6, 20)
            ..lineTo(10, 17),
          line,
        );
        break;

      case _FeedbackGlyphKind.bug:
        canvas.drawCircle(const Offset(12, 6.2), 2.2, line);
        canvas.drawOval(
          Rect.fromCenter(center: const Offset(12, 13), width: 6.2, height: 8.2),
          line,
        );
        canvas.drawPath(
          Path()
            ..moveTo(10.3, 4.4)
            ..lineTo(8.6, 2.8)
            ..moveTo(13.7, 4.4)
            ..lineTo(15.4, 2.8)
            ..moveTo(8.9, 9)
            ..lineTo(5.7, 7.2)
            ..moveTo(8.1, 13)
            ..lineTo(4.8, 13)
            ..moveTo(9, 16.5)
            ..lineTo(6.1, 19)
            ..moveTo(15.1, 9)
            ..lineTo(18.3, 7.2)
            ..moveTo(15.9, 13)
            ..lineTo(19.2, 13)
            ..moveTo(15, 16.5)
            ..lineTo(17.9, 19)
            ..moveTo(12, 9)
            ..lineTo(12, 17),
          line,
        );
        break;

      case _FeedbackGlyphKind.idea:
        canvas.drawPath(
          Path()
            ..moveTo(8.1, 10.1)
            ..cubicTo(8.1, 5.9, 10.1, 3.6, 12, 3.6)
            ..cubicTo(15.3, 3.6, 17.9, 6.1, 17.9, 9.5)
            ..cubicTo(17.9, 12.1, 16.5, 13.2, 15.1, 14.4)
            ..cubicTo(14.3, 15.1, 14, 16, 14, 17)
            ..lineTo(10, 17)
            ..cubicTo(10, 15.9, 9.7, 15.1, 8.9, 14.3)
            ..cubicTo(7.8, 13.1, 8.1, 11.8, 8.1, 10.1)
            ..close(),
          line,
        );
        canvas.drawLine(const Offset(10, 19), const Offset(14, 19), line);
        canvas.drawLine(const Offset(10.8, 21), const Offset(13.2, 21), line);
        canvas.drawLine(const Offset(12, 1.2), const Offset(12, 2.1), line);
        canvas.drawLine(const Offset(4.4, 5), const Offset(5.7, 6.1), line);
        canvas.drawLine(const Offset(19.6, 5), const Offset(18.3, 6.1), line);
        break;

      case _FeedbackGlyphKind.praise:
        canvas.drawPath(
          Path()
            ..moveTo(12, 20.1)
            ..cubicTo(10.6, 18.8, 4, 13.5, 4, 8.9)
            ..cubicTo(4, 4.4, 9.1, 2.3, 12, 7)
            ..cubicTo(14.9, 2.3, 20, 4.4, 20, 8.9)
            ..cubicTo(20, 13.5, 13.4, 18.8, 12, 20.1)
            ..close(),
          line,
        );
        break;
    }

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _FeedbackCategoryGlyphPainter oldDelegate) =>
      oldDelegate.kind != kind || oldDelegate.color != color;
}

class FeedbackScreen extends StatefulWidget {
  const FeedbackScreen({super.key});

  @override
  State<FeedbackScreen> createState() => _FeedbackScreenState();
}

enum _FeedbackGlyphKind { general, bug, idea, praise }

class _FeedbackScreenState extends State<FeedbackScreen> {
  static const _types = <(String, String, _FeedbackGlyphKind)>[
    ('general', 'General', _FeedbackGlyphKind.general),
    ('bug', 'Bug', _FeedbackGlyphKind.bug),
    ('feature', 'Idea', _FeedbackGlyphKind.idea),
    ('praise', 'Praise', _FeedbackGlyphKind.praise),
  ];

  final _messageController = TextEditingController();
  final _emailController = TextEditingController();
  String _type = 'general';
  int _rating = 0;
  bool _sending = false;

  @override
  void dispose() {
    _messageController.dispose();
    _emailController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final message = _messageController.text.trim();
    final email = _emailController.text.trim();
    if (message.length < 5) {
      context.showNovynAlert(const SnackBar(
        content: Text('Please write at least 5 characters.'),
        behavior: SnackBarBehavior.floating,
      ));
      return;
    }
    if (email.isNotEmpty &&
        !RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(email)) {
      context.showNovynAlert(const SnackBar(
        content: Text('Enter a valid email address or leave it blank.'),
        behavior: SnackBarBehavior.floating,
      ));
      return;
    }

    setState(() => _sending = true);
    try {
      final result = await ApiService.submitFeedback(
        type: _type,
        message: message,
        email: email,
        rating: _rating == 0 ? null : _rating,
      );
      if (!mounted) return;

      final delivery = result['email'] is Map
          ? Map<String, dynamic>.from(result['email'] as Map)
          : <String, dynamic>{};
      final adminSent = delivery['adminSent'] == true;
      final receiptSent = delivery['receiptSent'] == true;
      final reference = result['id']?.toString() ?? 'saved';

      String statusText;
      if (adminSent && receiptSent) {
        statusText =
            'Your feedback was saved and delivered to the Novyn team. A receipt was sent to $email.';
      } else if (adminSent) {
        statusText =
            'Your feedback was saved and delivered to the Novyn team. No email receipt was sent.';
      } else if (receiptSent && email.isNotEmpty) {
        statusText =
            'Your feedback was saved. A receipt was sent to $email, but the team email could not be delivered right now.';
      } else {
        statusText =
            'Your feedback was saved (reference: $reference), but email delivery is not confirmed. The team can still review your submission.';
      }

      await _showSuccessSheet(statusText);
      if (!mounted) return;
      _messageController.clear();
      _emailController.clear();
      _rating = 0;
      setState(() => _type = 'general');
    } catch (error) {
      if (!mounted) return;
      final errorMessage = error.toString().replaceFirst('Exception: ', '');
      context.showNovynAlert(SnackBar(
        content: Text(errorMessage),
        behavior: SnackBarBehavior.floating,
      ));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _showSuccessSheet(String message) async {
    final dark = Theme.of(context).brightness == Brightness.dark;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) {
        final ink = dark ? Colors.white : const Color(0xFF211728);
        final muted = dark ? Colors.white70 : const Color(0xFF77717B);
        return Container(
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(24, 12, 24, 22),
          decoration: BoxDecoration(
            color: dark ? const Color(0xFF19171F) : Colors.white,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(30)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Center(
                child: Container(
                  width: 48,
                  height: 5,
                  decoration: BoxDecoration(
                    color: dark ? const Color(0xFF5A5561) : const Color(0xFFD9D0C6),
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
              ),
              const SizedBox(height: 28),
              Container(
                width: 82,
                height: 82,
                decoration: BoxDecoration(
                  color: dark ? const Color(0xFF244D3E) : const Color(0xFFDDF5E9),
                  borderRadius: BorderRadius.circular(27),
                ),
                child: NovynIcon(
                  Icons.check_rounded,
                  size: 42,
                  color: dark ? const Color(0xFF9EE0BF) : const Color(0xFF3A8060),
                ),
              ),
              const SizedBox(height: 18),
              Text(
                'Feedback received',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: ink,
                  fontSize: 23,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -.4,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                message,
                textAlign: TextAlign.center,
                style: TextStyle(color: muted, fontSize: 14, height: 1.5),
              ),
              const SizedBox(height: 24),
              SizedBox(
                width: double.infinity,
                height: 54,
                child: FilledButton(
                  onPressed: () => Navigator.pop(sheetContext),
                  style: FilledButton.styleFrom(
                    backgroundColor: Theme.of(sheetContext).colorScheme.primary,
                    foregroundColor: Theme.of(sheetContext).colorScheme.onPrimary,
                    shape: const StadiumBorder(),
                  ),
                  child: const Text(
                    'Done',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _sectionLabel(
    String title, {
    String? optionalLabel,
    required Color ink,
    required Color muted,
  }) {
    return Padding(
      padding: const EdgeInsets.only(left: 1, top: 15, bottom: 8),
      child: Row(
        children: [
          Text(title, style: TextStyle(
            color: ink, fontSize: 14, fontWeight: FontWeight.w700,
            letterSpacing: -.2)),
          const Spacer(),
          if (optionalLabel != null)
            Text(optionalLabel, style: TextStyle(
              color: muted, fontSize: 14, fontWeight: FontWeight.w500)),
        ],
      ),
    );
  }

  Widget _categoryCard(
    (String, String, _FeedbackGlyphKind) item, {
    required Color accent,
    required Color onAccent,
    required Color surface,
    required Color ink,
    required Color border,
  }) {
    final selected = _type == item.$1;
    return Expanded(
      child: Semantics(
        button: true,
        selected: selected,
        label: item.$2,
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(25),
          child: InkWell(
            onTap: _sending ? null : () => setState(() => _type = item.$1),
            borderRadius: BorderRadius.circular(25),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 170),
              curve: Curves.easeOutCubic,
              height: 68,
              padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 9),
              decoration: BoxDecoration(
                color: selected ? accent : surface,
                borderRadius: BorderRadius.circular(25),
                border: Border.all(
                  color: selected ? accent : border.withValues(alpha: .7),
                ),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  _FeedbackCategoryGlyph(
                    kind: item.$3,
                    color: selected ? onAccent : accent,
                    size: 20,
                  ),
                  const SizedBox(height: 4),
                  Text(item.$2, maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: selected ? onAccent : ink,
                      fontSize: 11.5, fontWeight: FontWeight.w700,
                      letterSpacing: -.15,
                    )),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final accent = theme.colorScheme.primary;
    final onAccent = theme.colorScheme.onPrimary;
    final pageBg = dark ? NovynTheme.pageBg(context) : const Color(0xFFF3F1FC);
    final surface = dark ? const Color(0xFF252233) : Colors.white;
    final ink = dark ? const Color(0xFFF1EEFF) : const Color(0xFF211D3A);
    final muted = dark ? const Color(0xFFBDB8D5) : const Color(0xFF696482);
    final border = dark ? const Color(0xFF403A50) : const Color(0xFFE9E5F4);

    return Scaffold(
      backgroundColor: pageBg,
      resizeToAvoidBottomInset: true,
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ListView(
                physics: const BouncingScrollPhysics(),
                keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
                children: [
                  Row(
                    children: [
                      Material(
                        color: surface,
                        borderRadius: BorderRadius.circular(20),
                        child: InkWell(
                          onTap: () => Navigator.maybePop(context),
                          borderRadius: BorderRadius.circular(20),
                          child: SizedBox(
                            width: 42,
                            height: 42,
                            child: NovynIcon(Icons.arrow_back_rounded,
                                color: ink, size: 21),
                          ),
                        ),
                      ),
                      const SizedBox(width: 13),
                      Expanded(
                        child: Text('Send feedback', maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: ink, fontSize: 20.5,
                            fontWeight: FontWeight.w800, letterSpacing: -.55)),
                      ),
                    ],
                  ),
                  _sectionLabel("What's this about?", ink: ink, muted: muted),
                  Row(
                    children: [
                      _categoryCard(_types[0], accent: accent, onAccent: onAccent,
                        surface: surface, ink: ink, border: border),
                      const SizedBox(width: 8),
                      _categoryCard(_types[1], accent: accent, onAccent: onAccent,
                        surface: surface, ink: ink, border: border),
                      const SizedBox(width: 8),
                      _categoryCard(_types[2], accent: accent, onAccent: onAccent,
                        surface: surface, ink: ink, border: border),
                      const SizedBox(width: 8),
                      _categoryCard(_types[3], accent: accent, onAccent: onAccent,
                        surface: surface, ink: ink, border: border),
                    ],
                  ),
                  _sectionLabel("How's Novyn so far?",
                    optionalLabel: 'Optional', ink: ink, muted: muted),
                  Container(
                    height: 54,
                    padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 5),
                    decoration: BoxDecoration(
                      color: surface,
                      borderRadius: BorderRadius.circular(28),
                      border: Border.all(color: border.withValues(alpha: .65)),
                    ),
                    child: Row(
                      children: List.generate(5, (index) {
                        final value = index + 1;
                        final selected = value <= _rating;
                        return Expanded(
                          child: Semantics(
                            button: true,
                            selected: selected,
                            label: value.toString() + (value == 1 ? ' star' : ' stars'),
                            child: Material(
                              color: Colors.transparent,
                              child: InkWell(
                                onTap: _sending ? null : () => setState(
                                  () => _rating = _rating == value ? 0 : value),
                                customBorder: const CircleBorder(),
                                child: SizedBox(
                                  height: 48,
                                  child: Center(
                                    child: NovynIcon(
                                      selected ? Icons.star_rounded : Icons.star_outline_rounded,
                                      size: 27,
                                      color: accent,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        );
                      }),
                    ),
                  ),
                  _sectionLabel('Your message', ink: ink, muted: muted),
                  Container(
                    height: 174,
                    padding: const EdgeInsets.fromLTRB(15, 12, 14, 10),
                    decoration: BoxDecoration(
                      color: surface,
                      borderRadius: BorderRadius.circular(29),
                      border: Border.all(color: border.withValues(alpha: .65)),
                    ),
                    child: Column(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _messageController,
                            enabled: !_sending,
                            expands: true,
                            maxLines: null,
                            minLines: null,
                            maxLength: 2000,
                            maxLengthEnforcement: MaxLengthEnforcement.enforced,
                            textCapitalization: TextCapitalization.sentences,
                            textAlignVertical: TextAlignVertical.top,
                            style: TextStyle(color: ink, fontSize: 14, height: 1.4),
                            decoration: InputDecoration(
                              hintText: "Tell us what's on your mind...",
                              hintStyle: TextStyle(color: muted, fontSize: 14),
                              border: InputBorder.none,
                              enabledBorder: InputBorder.none,
                              focusedBorder: InputBorder.none,
                              disabledBorder: InputBorder.none,
                              counterText: '',
                              filled: false,
                              fillColor: Colors.transparent,
                              contentPadding: EdgeInsets.zero,
                            ),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Align(
                          alignment: Alignment.centerRight,
                          child: ValueListenableBuilder<TextEditingValue>(
                            valueListenable: _messageController,
                            builder: (context, value, child) => Text(
                              value.text.length.toString() + ' / 2000',
                              style: TextStyle(color: muted, fontSize: 11.5,
                                fontWeight: FontWeight.w500),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  Container(
                    height: 56,
                    padding: const EdgeInsets.symmetric(horizontal: 15),
                    decoration: BoxDecoration(
                      color: surface,
                      borderRadius: BorderRadius.circular(27),
                      border: Border.all(color: border.withValues(alpha: .65)),
                    ),
                    child: Row(
                      children: [
                        NovynIcon(Icons.mail_outline_rounded, color: accent, size: 24),
                        const SizedBox(width: 14),
                        Expanded(
                          child: TextField(
                            controller: _emailController,
                            enabled: !_sending,
                            keyboardType: TextInputType.emailAddress,
                            textInputAction: TextInputAction.done,
                            autofillHints: const [AutofillHints.email],
                            autocorrect: false,
                            style: TextStyle(color: ink, fontSize: 13.5),
                            decoration: InputDecoration(
                              hintText: 'Email for a reply (optional)',
                              hintStyle: TextStyle(color: muted, fontSize: 14.5),
                              border: InputBorder.none,
                              enabledBorder: InputBorder.none,
                              focusedBorder: InputBorder.none,
                              disabledBorder: InputBorder.none,
                              filled: false,
                              fillColor: Colors.transparent,
                              contentPadding: EdgeInsets.zero,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 6, 14, 8),
              child: SizedBox(
                width: double.infinity,
                height: 54,
                child: FilledButton.icon(
                  onPressed: _sending ? null : _submit,
                  style: FilledButton.styleFrom(
                    backgroundColor: accent,
                    foregroundColor: onAccent,
                    disabledBackgroundColor: accent.withValues(alpha: .58),
                    shape: const StadiumBorder(),
                    elevation: 0,
                  ),
                  icon: _sending
                      ? SizedBox(width: 19, height: 19,
                          child: CircularProgressIndicator(strokeWidth: 2,
                            color: onAccent))
                      : const NovynIcon(Icons.send_rounded, size: 21),
                  label: Text(_sending ? 'Sending...' : 'Send feedback',
                    style: const TextStyle(fontSize: 15.5,
                      fontWeight: FontWeight.w800, letterSpacing: -.15)),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
