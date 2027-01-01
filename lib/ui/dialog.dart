// Common widgets: text dialog.

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../l10n/l10n.dart';
import '../theme.dart';
import 'buttons.dart';
import 'menu.dart';
import 'modal_depth.dart';
import 'scroll_edge_fade.dart';

// ───────────── Text dialog ─────────────

OverlayEntry? _dialogEntry;
AppModalLease? _dialogLease;
VoidCallback? _dialogOnClose;
FocusReturn? _dialogFocus;

/// Closes the card opened by [showDialogCard], if any, and gives focus back to
/// what was focused before it opened. Returns false when no card was open.
bool closeDialogCard() => _closeDialogCard(notify: true);

bool _closeDialogCard({required bool notify}) {
  final entry = _dialogEntry;
  if (entry == null) return false;
  _dialogEntry = null;
  final lease = _dialogLease;
  _dialogLease = null;
  final onClose = _dialogOnClose;
  _dialogOnClose = null;
  entry.remove();
  lease?.release();
  final back = _dialogFocus;
  _dialogFocus = null;
  if (notify) {
    back?.restore();
    onClose?.call();
  }
  return true;
}

/// A centered dialog card: title + close button + [body]. Dismissed by clicking outside, Esc or the close button.
/// Returns a close function; [onClose] is called on dismissal (however it was dismissed).
VoidCallback showDialogCard(
  BuildContext context, {
  required String title,
  required Widget Function(VoidCallback close) body,
  double width = 480,
  VoidCallback? onClose,
}) {
  _closeDialogCard(notify: false);
  final lease = AppModalLease()..acquire();
  late final OverlayEntry self;
  void close() {
    if (!identical(_dialogEntry, self)) return;
    _closeDialogCard(notify: true);
  }

  _dialogLease = lease;
  _dialogOnClose = onClose;
  _dialogFocus = FocusReturn();
  self = _dialogEntry = OverlayEntry(
    builder: (_) =>
        _DialogCard(title: title, width: width, body: body, close: close),
  );
  Overlay.of(context, rootOverlay: true).insert(self);
  return close;
}

class _DialogCard extends StatefulWidget {
  const _DialogCard({
    required this.title,
    required this.width,
    required this.body,
    required this.close,
  });
  final String title;
  final double width;
  final Widget Function(VoidCallback close) body;
  final VoidCallback close;

  @override
  State<_DialogCard> createState() => _DialogCardState();
}

class _DialogCardState extends State<_DialogCard> {
  /// The body takes the initial focus; the header's close button is only
  /// reached by moving up from it, or when the body has nothing to focus.
  final _body = GlobalKey<FocusAnchorState>();

  @override
  Widget build(BuildContext context) {
    return Shortcuts(
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.escape): DismissIntent(),
      },
      child: Actions(
        actions: {
          DismissIntent: CallbackAction<DismissIntent>(
            onInvoke: (_) {
              widget.close();
              return null;
            },
          ),
        },
        child: ModalFocusScope(
          primary: _body,
          child: Stack(
            children: [
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: widget.close,
                  child: ColoredBox(color: ba(0.65)),
                ),
              ),
              Center(
                child: TweenAnimationBuilder<double>(
                  tween: Tween(begin: 0, end: 1),
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.easeOutCubic,
                  builder: (_, t, c) => Opacity(
                    opacity: t,
                    child: Transform.scale(scale: 0.96 + 0.04 * t, child: c),
                  ),
                  child: Container(
                    width: widget.width,
                    constraints: const BoxConstraints(maxHeight: 560),
                    padding: const EdgeInsets.fromLTRB(32, 28, 32, 32),
                    decoration: squircle(
                      24,
                      color: P.dark ? const Color(0xFF1C1C1F) : P.floating,
                      side: BorderSide(color: P.dark ? wa(0.08) : ba(0.08)),
                      shadows: [
                        BoxShadow(
                          color: ba(P.dark ? 0.6 : 0.2),
                          blurRadius: 48,
                          offset: const Offset(0, 20),
                        ),
                      ],
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: tx(widget.title, 20, w: w700, f: F.semi),
                            ),
                            IconBtn(
                              'close',
                              size: BtnSize.s,
                              tip: context.l10n.actionClose,
                              onTap: widget.close,
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),
                        Flexible(
                          child: FocusAnchor(
                            key: _body,
                            child: widget.body(widget.close),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A dialog for reading a long text (e.g. a full playlist description).
void showTextDialog(BuildContext context, String title, String text) {
  showDialogCard(
    context,
    title: title,
    body: (_) => ScrollEdgeFade(
      child: SingleChildScrollView(
        child: CjkText(
          text,
          style: ts(14, w: w500, c: P.muted, h: 24 / 14),
        ),
      ),
    ),
  );
}
