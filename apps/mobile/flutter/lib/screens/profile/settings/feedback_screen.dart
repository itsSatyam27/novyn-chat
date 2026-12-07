import 'package:flutter/material.dart';
import 'package:novyn/widgets/novyn_alert.dart';

import '../../../services/api_service.dart';
import '../../../theme/novyn_theme.dart';

class FeedbackScreen extends StatefulWidget {
  const FeedbackScreen({super.key});

  @override
  State<FeedbackScreen> createState() => _FeedbackScreenState();
}

class _FeedbackScreenState extends State<FeedbackScreen> {
  static const _types = <(String, String, IconData, Color, Color)>[
    ('general', 'General', Icons.chat_bubble_outline_rounded,
        Color(0xFF51433F), Color(0xFFFFE69A)),
    ('bug', 'Bug report', Icons.pest_control_rounded,
        Color(0xFFBE574D), Color(0xFFF7D9D6)),
    ('feature', 'Feature request', Icons.lightbulb_outline_rounded,
        Color(0xFFB88725), Color(0xFFFFE69A)),
    ('praise', 'Praise', Icons.favorite_border_rounded,
        Color(0xFFC7527D), Color(0xFFF5D5E1)),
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
                child: Icon(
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
    required Color muted,
  }) {
    return Padding(
      padding: const EdgeInsets.only(left: 2, top: 22, bottom: 11),
      child: Row(
        children: [
          Text(
            title.toUpperCase(),
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w800,
              letterSpacing: 1.35,
              color: muted,
            ),
          ),
          if (optionalLabel != null) ...[
            const SizedBox(width: 8),
            Text(
              optionalLabel,
              style: TextStyle(
                fontSize: 12,
                color: muted.withValues(alpha: .9),
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _categoryCard(
    (String, String, IconData, Color, Color) item,
    Color ink,
    Color surface,
    Color border,
  ) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final selected = _type == item.$1;
    final background = dark
        ? (selected ? Theme.of(context).colorScheme.primary.withValues(alpha: .22) : const Color(0xFF211F2A))
        : (selected ? Theme.of(context).colorScheme.primary : surface);
    final foreground = selected
        ? Theme.of(context).colorScheme.onPrimary
        : (dark ? Colors.white : const Color(0xFF211D35));
    return Expanded(
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: _sending ? null : () => setState(() => _type = item.$1),
          borderRadius: BorderRadius.circular(24),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            height: 46,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: background,
              borderRadius: BorderRadius.circular(28),
              border: Border.all(
                color: selected ? background : border.withValues(alpha: .95),
                width: selected ? 1 : 1.3,
              ),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(selected ? Icons.check_rounded : item.$3,
                    color: foreground, size: 17),
                const SizedBox(width: 7),
                Flexible(
                  child: Text(item.$2, maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700,
                      color: foreground)),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final pageBg = dark ? NovynTheme.pageBg(context) : const Color(0xFFF8F6FF);
    final surface = dark ? const Color(0xFF19171F) : Colors.white;
    final ink = dark ? Colors.white : const Color(0xFF211D35);
    final muted = dark ? Colors.white70 : const Color(0xFF77718F);
    final border = dark ? const Color(0xFF514B5A) : const Color(0xFFE6E0F3);

    return Scaffold(
      backgroundColor: pageBg,
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ListView(
                physics: const BouncingScrollPhysics(),
                keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                padding: const EdgeInsets.fromLTRB(18, 10, 18, 10),
                children: [
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Row(
                      children: [
                        Material(
                          color: surface,
                          shape: const CircleBorder(),
                          child: InkWell(
                            customBorder: const CircleBorder(),
                            onTap: () => Navigator.maybePop(context),
                            child: Container(
                              width: 54, height: 54,
                              decoration: BoxDecoration(shape: BoxShape.circle,
                                border: Border.all(color: border.withValues(alpha: .8))),
                              child: Icon(Icons.arrow_back_rounded, color: ink, size: 23),
                            ),
                          ),
                        ),
                        const SizedBox(width: 14),
                        Text('Send feedback', style: TextStyle(
                          fontSize: 22, fontWeight: FontWeight.w800,
                          color: ink, letterSpacing: -.55)),
                      ],
                    ),
                  ),
                  _sectionLabel("What's this about?", muted: muted),
                  Row(children: [
                    _categoryCard(_types[0], ink, surface, border),
                    const SizedBox(width: 10),
                    _categoryCard(_types[1], ink, surface, border),
                  ]),
                  const SizedBox(height: 10),
                  Row(children: [
                    _categoryCard(_types[2], ink, surface, border),
                    const SizedBox(width: 10),
                    _categoryCard(_types[3], ink, surface, border),
                  ]),
                  _sectionLabel('Rating', optionalLabel: 'Optional', muted: muted),
                  Container(
                    padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 7),
                    decoration: BoxDecoration(color: surface,
                      borderRadius: BorderRadius.circular(24),
                      border: Border.all(color: border.withValues(alpha: .8))),
                    child: Row(
                      children: List.generate(5, (index) {
                        final value = index + 1;
                        final selected = value <= _rating;
                        return Expanded(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 3),
                            child: Material(
                              color: dark ? const Color(0xFF292536) : const Color(0xFFF7F3FE),
                              borderRadius: BorderRadius.circular(16),
                              child: InkWell(
                                onTap: _sending ? null : () => setState(
                                  () => _rating = _rating == value ? 0 : value),
                                borderRadius: BorderRadius.circular(16),
                                child: SizedBox(height: 52,
                                  child: Icon(selected ? Icons.star_rounded : Icons.star_outline_rounded,
                                    size: 27,
                                    color: selected ? const Color(0xFF8068D8) : const Color(0xFF9A91C2))),
                              ),
                            ),
                          ),
                        );
                      }),
                    ),
                  ),
                  _sectionLabel('Your message', muted: muted),
                  Container(
                    decoration: BoxDecoration(color: surface,
                      borderRadius: BorderRadius.circular(23),
                      border: Border.all(color: border.withValues(alpha: .8))),
                    child: Column(
                      children: [
                        TextField(
                          controller: _messageController,
                          enabled: !_sending,
                          minLines: 5,
                          maxLines: 7,
                          maxLength: 2000,
                          textCapitalization: TextCapitalization.sentences,
                          style: TextStyle(color: ink, fontSize: 14, height: 1.4),
                          buildCounter: (context, {required currentLength, required isFocused, maxLength}) =>
                            Padding(
                              padding: const EdgeInsets.only(right: 16, bottom: 8),
                              child: Align(
                                alignment: Alignment.centerRight,
                                child: Text('$currentLength / 2000',
                                  style: TextStyle(color: muted, fontSize: 12,
                                    fontWeight: FontWeight.w600)),
                              ),
                            ),
                          decoration: InputDecoration(
                            hintText: "Tell us what's on your mind...",
                            hintStyle: TextStyle(color: muted, fontSize: 15),
                            border: InputBorder.none,
                            enabledBorder: InputBorder.none,
                            focusedBorder: InputBorder.none,
                            disabledBorder: InputBorder.none,
                            contentPadding: const EdgeInsets.fromLTRB(18, 18, 18, 8),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
                          child: Container(
                            height: 54,
                            decoration: BoxDecoration(
                              color: dark ? const Color(0xFF292536) : const Color(0xFFF4F0FC),
                              borderRadius: BorderRadius.circular(18)),
                            child: TextField(
                              controller: _emailController,
                              enabled: !_sending,
                              keyboardType: TextInputType.emailAddress,
                              textInputAction: TextInputAction.done,
                              autofillHints: const [AutofillHints.email],
                              style: TextStyle(color: ink, fontSize: 14),
                              decoration: InputDecoration(
                                hintText: 'Email for a reply (optional)',
                                hintStyle: TextStyle(color: muted, fontSize: 14),
                                prefixIcon: Icon(Icons.mail_outline_rounded, color: muted, size: 21),
                                border: InputBorder.none,
                                enabledBorder: InputBorder.none,
                                focusedBorder: InputBorder.none,
                                disabledBorder: InputBorder.none,
                                contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
                              ),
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
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 14),
              child: SizedBox(
                width: double.infinity,
                height: 54,
                child: FilledButton.icon(
                  onPressed: _sending ? null : _submit,
                  style: FilledButton.styleFrom(
                    backgroundColor: Theme.of(context).colorScheme.primary,
                    foregroundColor: Theme.of(context).colorScheme.onPrimary,
                    disabledBackgroundColor: Theme.of(context).colorScheme.primary.withValues(alpha: .58),
                    shape: const StadiumBorder(),
                  ),
                  icon: _sending
                      ? SizedBox(width: 18, height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2,
                            color: Theme.of(context).colorScheme.onPrimary))
                      : const Icon(Icons.send_rounded, size: 20),
                  label: Text(_sending ? 'Sending...' : 'Send feedback',
                    style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800)),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
