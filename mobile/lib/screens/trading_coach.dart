import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/api.dart';

typedef _Exchange = ({String question, String reply});

class TradingCoachScreen extends StatefulWidget {
  const TradingCoachScreen({super.key, required this.api});

  final ApiClient api;

  @override
  State<TradingCoachScreen> createState() => _TradingCoachScreenState();
}

class _TradingCoachScreenState extends State<TradingCoachScreen> {
  static const _starters = [
    (
      label: 'Protective put vs collar',
      question:
          'Compare a protective put and a collar. What does each hedge cover, and what are the trade-offs?',
    ),
    (
      label: 'Hedge an index position',
      question:
          'How do puts and futures differ as hedges for a hypothetical index position?',
    ),
    (
      label: 'Build better trading habits',
      question:
          'How can I use a paper-trading journal to judge my decision quality and expectancy after costs?',
    ),
  ];

  final _draft = TextEditingController();
  final _scroll = ScrollController();
  final _history = <_Exchange>[];
  String? _pending;
  String? _error;
  bool _sending = false;

  Future<void> _send(String raw) async {
    final question = raw.trim();
    if (question.isEmpty || _sending) return;
    if (question.runes.length > 1000) {
      setState(() => _error = 'Use 1,000 characters or fewer.');
      return;
    }
    _draft.clear();
    setState(() {
      _pending = question;
      _error = null;
      _sending = true;
    });
    _followConversation();
    try {
      final response = await widget.api.write(
        'POST',
        '/coach/chat',
        body: {
          'question': question,
          'history': _history
              .skip(math.max(0, _history.length - 4))
              .map((turn) => {'question': turn.question, 'reply': turn.reply})
              .toList(),
        },
      );
      final reply = text(response['reply'], '').trim();
      if (reply.isEmpty) {
        throw const ApiException('Trading Coach returned an empty reply.');
      }
      if (!mounted) return;
      setState(() {
        _history.add((question: question, reply: reply));
        _pending = null;
      });
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = error is ApiException
              ? error.message
              : 'The message could not be sent. Try again.',
        );
      }
    } finally {
      if (mounted) {
        setState(() => _sending = false);
        _followConversation();
      }
    }
  }

  void _followConversation() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final bottom = _scroll.position.maxScrollExtent;
      if (MediaQuery.disableAnimationsOf(context)) {
        _scroll.jumpTo(bottom);
      } else {
        _scroll.animateTo(
          bottom,
          duration: const Duration(milliseconds: 230),
          curve: Curves.easeOut,
        );
      }
    });
  }

  @override
  void dispose() {
    _draft.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640),
        child: Column(
          children: [
            Expanded(
              child: ListView(
                controller: _scroll,
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                children: [
                  const _CoachIntro(),
                  if (_history.isEmpty && _pending == null)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      child: Wrap(
                        spacing: 8,
                        children: [
                          for (final starter in _starters)
                            ActionChip(
                              label: Text(starter.label),
                              onPressed: _sending
                                  ? null
                                  : () => _send(starter.question),
                            ),
                        ],
                      ),
                    ),
                  for (var i = 0; i < _history.length; i++) ...[
                    _MessageBubble(
                      message: _history[i].question,
                      fromUser: true,
                    ),
                    _MessageBubble(
                      key: ValueKey(('reply', i)),
                      message: _history[i].reply,
                    ),
                  ],
                  if (_pending case final pending?)
                    _MessageBubble(message: pending, fromUser: true),
                  if (_sending) const _CoachTyping(),
                  if (_error case final error?)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Card(
                        color: colors.errorContainer,
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
                          child: Row(
                            children: [
                              Expanded(
                                child: Semantics(
                                  liveRegion: true,
                                  child: Text(
                                    error,
                                    style: TextStyle(
                                      color: colors.onErrorContainer,
                                    ),
                                  ),
                                ),
                              ),
                              if (_pending case final pending?)
                                TextButton(
                                  onPressed: () => _send(pending),
                                  child: const Text('Retry'),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            DecoratedBox(
              decoration: BoxDecoration(
                color: colors.surface,
                border: Border(top: BorderSide(color: colors.outlineVariant)),
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _draft,
                            enabled: !_sending,
                            minLines: 1,
                            maxLines: 3,
                            maxLength: 1000,
                            textInputAction: TextInputAction.send,
                            onSubmitted: _send,
                            decoration: const InputDecoration(
                              hintText: 'Ask about a hedge',
                              counterText: '',
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        IconButton.filled(
                          tooltip: 'Send message',
                          onPressed: _sending ? null : () => _send(_draft.text),
                          icon: const Icon(Icons.arrow_upward_rounded),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Trading education · Chats sent to Groq',
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CoachIntro extends StatelessWidget {
  const _CoachIntro();

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(18),
      gradient: const LinearGradient(
        colors: [Color(0xff0b3029), Color(0xff16483a)],
      ),
    ),
    child: Padding(
      padding: const EdgeInsets.all(18),
      child: Row(
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: const BoxDecoration(
              shape: BoxShape.circle,
              color: Color(0xffc3f0da),
            ),
            child: const Icon(
              Icons.auto_awesome,
              color: Color(0xff105540),
              size: 21,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              'Compare hedges or review your trading routine.',
              style: Theme.of(
                context,
              ).textTheme.titleMedium?.copyWith(color: const Color(0xffecf9f1)),
            ),
          ),
        ],
      ),
    ),
  );
}

class _MessageBubble extends StatelessWidget {
  const _MessageBubble({
    super.key,
    required this.message,
    this.fromUser = false,
  });

  final String message;
  final bool fromUser;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final bubble = Container(
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 14),
      decoration: BoxDecoration(
        color: fromUser ? colors.primaryContainer : colors.surface,
        border: Border.all(
          color: fromUser ? Colors.transparent : colors.outlineVariant,
        ),
        borderRadius: BorderRadius.circular(16),
      ),
      child: SelectableText(
        message,
        style: TextStyle(
          height: 1.4,
          color: fromUser ? colors.onPrimaryContainer : colors.onSurface,
        ),
      ),
    );
    return Padding(
      padding: EdgeInsets.only(
        top: 12,
        left: fromUser ? 30 : 0,
        right: fromUser ? 0 : 24,
      ),
      child: Align(
        alignment: fromUser ? Alignment.centerRight : Alignment.centerLeft,
        child: fromUser || MediaQuery.disableAnimationsOf(context)
            ? bubble
            : TweenAnimationBuilder<double>(
                tween: Tween(begin: 0, end: 1),
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOut,
                child: bubble,
                builder: (context, progress, child) => Opacity(
                  opacity: progress,
                  child: Transform.translate(
                    offset: Offset(0, (1 - progress) * 6),
                    child: child,
                  ),
                ),
              ),
      ),
    );
  }
}

class _CoachTyping extends StatefulWidget {
  const _CoachTyping();

  @override
  State<_CoachTyping> createState() => _CoachTypingState();
}

class _CoachTypingState extends State<_CoachTyping>
    with SingleTickerProviderStateMixin {
  late final _motion = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _motion.stop();
    } else if (!_motion.isAnimating) {
      _motion.repeat();
    }
  }

  @override
  void dispose() {
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 14, left: 6),
      child: Semantics(
        label: 'Trading Coach is preparing a reply',
        liveRegion: true,
        child: AnimatedBuilder(
          animation: _motion,
          builder: (context, child) => Row(
            children: [
              Icon(Icons.auto_awesome, size: 16, color: colors.primary),
              const SizedBox(width: 8),
              for (var i = 0; i < 3; i++)
                Transform.translate(
                  offset: Offset(
                    0,
                    -math.max(
                          0,
                          math.sin(math.pi * 2 * (_motion.value - i / 6)),
                        ) *
                        4,
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 2),
                    child: Icon(Icons.circle, size: 6, color: colors.primary),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
