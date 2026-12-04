import 'package:flutter/material.dart';

import '../theme.dart';

/// A compact composer; empty drafts never reserve a disabled send button.
/// Action hit areas stay 48 logical pixels even though the artwork is smaller.
class ChatComposer extends StatelessWidget {
  const ChatComposer({
    super.key,
    required this.controller,
    required this.onVoice,
    required this.onAttachments,
    required this.onSend,
    this.sending = false,
    this.picking = false,
    this.voiceMode = false,
    this.voiceInput,
    this.focusNode,
  });

  final TextEditingController controller;
  final VoidCallback onVoice;
  final VoidCallback onAttachments;
  final VoidCallback onSend;
  final bool sending;
  final bool picking;
  final bool voiceMode;
  final Widget? voiceInput;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) =>
      ValueListenableBuilder<TextEditingValue>(
        valueListenable: controller,
        builder: (context, value, _) {
          final hasText = value.text.trim().isNotEmpty;
          final actionStyle = IconButton.styleFrom(
            minimumSize: const Size(48, 48),
            maximumSize: const Size(48, 48),
            padding: EdgeInsets.zero,
            foregroundColor: LinkxTheme.ink,
            disabledForegroundColor: LinkxTheme.muted,
          );
          final inputBorder = OutlineInputBorder(
            borderRadius: BorderRadius.circular(22),
            borderSide: BorderSide.none,
          );
          return Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              IconButton(
                tooltip: voiceMode ? '切换文字' : '语音消息',
                style: actionStyle,
                onPressed: sending || picking ? null : onVoice,
                icon: Icon(
                  voiceMode
                      ? Icons.keyboard_alt_outlined
                      : Icons.mic_none_rounded,
                  size: 24,
                ),
              ),
              Expanded(
                child: voiceMode
                    ? (voiceInput ?? const SizedBox(height: 48))
                    : TextField(
                        controller: controller,
                        focusNode: focusNode,
                        minLines: 1,
                        maxLines: 5,
                        textInputAction: TextInputAction.newline,
                        onTapOutside: (_) => FocusScope.of(context).unfocus(),
                        style: const TextStyle(
                          fontSize: 15,
                          color: LinkxTheme.ink,
                          height: 1.45,
                        ),
                        decoration: InputDecoration(
                          hintText: '发送消息…',
                          hintStyle: const TextStyle(
                            color: LinkxTheme.muted,
                            fontSize: 14,
                          ),
                          filled: true,
                          fillColor: const Color(0xFFF3F5F8),
                          isDense: true,
                          constraints: const BoxConstraints(minHeight: 48),
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 13,
                          ),
                          border: inputBorder,
                          enabledBorder: inputBorder,
                          focusedBorder: inputBorder,
                        ),
                      ),
              ),
              IconButton(
                tooltip: '添加附件',
                style: actionStyle,
                onPressed: sending || picking ? null : onAttachments,
                icon: const Icon(Icons.add_circle_outline_rounded, size: 25),
              ),
              AnimatedSize(
                duration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : const Duration(milliseconds: 160),
                curve: Curves.easeOutCubic,
                alignment: Alignment.centerRight,
                child: !voiceMode && (hasText || sending)
                    ? IconButton(
                        tooltip: sending ? '正在发送' : '发送',
                        style: actionStyle,
                        onPressed: sending || !hasText ? null : onSend,
                        icon: Container(
                          width: 36,
                          height: 36,
                          alignment: Alignment.center,
                          decoration: const BoxDecoration(
                            color: LinkxTheme.blue,
                            shape: BoxShape.circle,
                          ),
                          child: sending
                              ? const SizedBox.square(
                                  dimension: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                    semanticsLabel: '正在发送',
                                  ),
                                )
                              : const Icon(
                                  Icons.arrow_upward_rounded,
                                  size: 22,
                                  color: Colors.white,
                                ),
                        ),
                      )
                    : const SizedBox(width: 0, height: 48),
              ),
            ],
          );
        },
      );
}
