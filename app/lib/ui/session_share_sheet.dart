import 'package:flutter/material.dart';

import '../theme.dart';
import 'shared.dart';

enum _SessionShareAction { invite, copy }

/// A deliberate share choice. No clipboard access or recipient selection is
/// performed until the user chooses an action and this sheet has fully closed.
Future<void> showSessionShareSheet({
  required BuildContext context,
  required String title,
  required String detail,
  required Future<void> Function() onCopy,
  required Future<void> Function() onInvite,
}) async {
  if (!context.mounted) return;
  FocusManager.instance.primaryFocus?.unfocus();
  final navigator = Navigator.of(context);
  final route = ModalBottomSheetRoute<_SessionShareAction>(
    builder: (_) => _SessionShareSheet(title: title, detail: detail),
    capturedThemes: InheritedTheme.capture(
      from: context,
      to: navigator.context,
    ),
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.white,
    elevation: 0,
    showDragHandle: false,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(14)),
    ),
  );
  final action = await navigator.push(route);
  // A popped route can still be animating. Do not open the recipient picker or
  // show clipboard feedback underneath a closing sheet.
  await route.completed;
  if (!context.mounted || action == null) return;
  await runAction(
    context,
    action == _SessionShareAction.invite ? onInvite : onCopy,
  );
}

class _SessionShareSheet extends StatefulWidget {
  const _SessionShareSheet({required this.title, required this.detail});
  final String title;
  final String detail;

  @override
  State<_SessionShareSheet> createState() => _SessionShareSheetState();
}

class _SessionShareSheetState extends State<_SessionShareSheet> {
  bool closing = false;

  void _select(_SessionShareAction action) {
    if (closing) return;
    setState(() => closing = true);
    Navigator.pop(context, action);
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    top: false,
    child: ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * .85,
        maxWidth: 640,
      ),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    '分享邀请',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                IconButton(
                  tooltip: '关闭',
                  onPressed: closing ? null : () => Navigator.pop(context),
                  icon: const Icon(Icons.close_rounded, size: 22),
                ),
              ],
            ),
            const SizedBox(height: 12),
            DecoratedBox(
              decoration: BoxDecoration(
                color: LinkxTheme.canvas,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.title,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    if (widget.detail.trim().isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(
                        widget.detail,
                        style: Theme.of(context).textTheme.bodyMedium
                            ?.copyWith(color: const Color(0xFF596579)),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: 20),
            FilledButton.icon(
              onPressed: closing
                  ? null
                  : () => _select(_SessionShareAction.invite),
              icon: const Icon(Icons.person_add_alt_1_outlined, size: 21),
              label: const Text('发送给好友或群', textAlign: TextAlign.center),
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 14,
                ),
              ),
            ),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: closing
                  ? null
                  : () => _select(_SessionShareAction.copy),
              icon: const Icon(Icons.copy_outlined, size: 20),
              label: const Text('复制邀请信息', textAlign: TextAlign.center),
              style: OutlinedButton.styleFrom(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 14,
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
