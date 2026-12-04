import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

/// Keeps an actual visible message stationary when a reverse history list
/// changes. A measured row is used instead of the estimated maxScrollExtent:
/// variable-height text, photos and unloaded history make that estimate drift.
class ChatScrollController extends ScrollController {
  final Map<Key, BuildContext> _rows = {};
  _ReadingAnchor? _anchor;

  void preserveReadingPosition() {
    if (_anchor != null ||
        !hasClients ||
        position.pixels < 80 ||
        position.isScrollingNotifier.value) {
      return;
    }
    for (final context in _rows.values) {
      final box = context.findRenderObject();
      if (box is! RenderBox || !box.attached || !box.hasSize) continue;
      final RenderObject? viewport = RenderAbstractViewport.maybeOf(box);
      if (viewport is! RenderBox || !viewport.hasSize) continue;
      final y = box.localToGlobal(Offset.zero, ancestor: viewport).dy;
      if (y >= 0 && y < viewport.size.height) {
        RenderObject child = box;
        while (child.parent != null &&
            child.parent is! RenderSliverMultiBoxAdaptor) {
          child = child.parent!;
        }
        final data = child.parentData;
        if (data is SliverMultiBoxAdaptorParentData &&
            data.layoutOffset != null) {
          _anchor = _ReadingAnchor(child, data.layoutOffset!);
          return;
        }
      }
    }
  }

  void releaseReadingPosition() => _anchor = null;

  double? _takeCorrection() {
    final anchor = _anchor;
    _anchor = null;
    if (anchor == null || !anchor.row.attached) {
      return null;
    }
    final data = anchor.row.parentData;
    if (data is! SliverMultiBoxAdaptorParentData || data.layoutOffset == null) {
      return null;
    }
    // In a reverse list, the sliver layout offset anchors the row's bottom
    // edge. Reading it during layout does not query unpermitted child sizes.
    return data.layoutOffset! - anchor.layoutOffset;
  }

  @override
  ScrollPosition createScrollPosition(
    ScrollPhysics physics,
    ScrollContext context,
    ScrollPosition? oldPosition,
  ) => _ChatScrollPosition(
    controller: this,
    physics: physics,
    context: context,
    oldPosition: oldPosition,
  );
}

class _ReadingAnchor {
  _ReadingAnchor(this.row, this.layoutOffset);
  final RenderObject row;
  final double layoutOffset;
}

class _ChatScrollPosition extends ScrollPositionWithSingleContext {
  _ChatScrollPosition({
    required this.controller,
    required super.physics,
    required super.context,
    super.oldPosition,
  });
  final ChatScrollController controller;

  @override
  bool applyContentDimensions(double minScrollExtent, double maxScrollExtent) {
    final correction = controller._takeCorrection();
    if (correction != null && correction.abs() > .1) {
      final adjusted = (pixels + correction).clamp(
        minScrollExtent,
        maxScrollExtent,
      );
      if ((adjusted - pixels).abs() > .1) {
        // Ask the viewport to relayout before painting. A post-frame jump would
        // visibly flash the wrong row for one frame on every incoming message.
        correctPixels(adjusted);
        return false;
      }
    }
    return super.applyContentDimensions(minScrollExtent, maxScrollExtent);
  }
}

class AnchoredChatMessage extends StatefulWidget {
  const AnchoredChatMessage({
    required super.key,
    required this.controller,
    required this.child,
  });
  final ChatScrollController controller;
  final Widget child;

  @override
  State<AnchoredChatMessage> createState() => _AnchoredChatMessageState();
}

class _AnchoredChatMessageState extends State<AnchoredChatMessage> {
  @override
  void initState() {
    super.initState();
    widget.controller._rows[widget.key!] = context;
  }

  @override
  void dispose() {
    widget.controller._rows.remove(widget.key);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
