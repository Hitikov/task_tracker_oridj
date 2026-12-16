import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/agent_plan.dart';
import '../models/project.dart';
import '../state/agent_providers.dart';
import '../state/members_providers.dart';
import '../state/projects_providers.dart';
import '../widgets/section_placeholder.dart';

const _suggestions = <String>[
  'Что делает агент?',
  'Создай задачу «Исправить вход» с высоким приоритетом',
  'Покажи задачи проекта',
];

class AgentPage extends ConsumerStatefulWidget {
  const AgentPage({super.key});

  @override
  ConsumerState<AgentPage> createState() => _AgentPageState();
}

class _AgentPageState extends ConsumerState<AgentPage> {
  final _controller = TextEditingController();
  final _scroll = ScrollController();
  bool _atBottom = true;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onTextChanged);
    _scroll.addListener(_onScroll);
  }

  @override
  void dispose() {
    _controller.removeListener(_onTextChanged);
    _scroll.removeListener(_onScroll);
    _controller.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _onTextChanged() => setState(() {});

  void _onScroll() {
    if (!_scroll.hasClients || !mounted) {
      return;
    }
    final position = _scroll.position;
    final atBottom = position.pixels >= position.maxScrollExtent - 96;
    if (atBottom != _atBottom) {
      setState(() => _atBottom = atBottom);
    }
  }

  void _scheduleScroll() {
    if (!_atBottom) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) {
        return;
      }
      _scroll.animateTo(
        _scroll.position.maxScrollExtent,
        duration: const Duration(milliseconds: 240),
        curve: Curves.easeOut,
      );
    });
  }

  void _send() {
    final text = _controller.text.trim();
    if (text.isEmpty) {
      return;
    }
    final project = ref.read(selectedProjectProvider);
    if (project == null) {
      return;
    }
    final notifier = ref.read(agentChatProvider(project.id).notifier);
    if (notifier.isSending) {
      return;
    }
    _controller.clear();
    notifier.send(text);
  }

  void _submitSuggestion(String text) {
    _controller.text = text;
    _send();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final Project? project = ref.watch(selectedProjectProvider);

    ref.listen<Project?>(selectedProjectProvider, (previous, next) {
      if (previous?.id != next?.id) {
        _controller.clear();
        _atBottom = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || !_scroll.hasClients) {
            return;
          }
          _scroll.jumpTo(_scroll.position.maxScrollExtent);
        });
      }
    });

    if (project == null) {
      return const SectionPlaceholder(
        icon: Icons.smart_toy_outlined,
        title: 'ИИ-агент',
        description: 'Выберите проект — ассистент сможет отвечать на вопросы '
            'и изменять задачи выбранного проекта.',
      );
    }

    final messages = ref.watch(agentChatProvider(project.id)).value ??
        const <AgentMessage>[];
    final notifier = ref.read(agentChatProvider(project.id).notifier);
    final projects = ref.watch(projectsProvider).value ?? const <Project>[];

    ref.listen<AsyncValue<List<AgentMessage>>>(
      agentChatProvider(project.id),
      (previous, next) {
        final before = previous?.value?.length ?? 0;
        final after = next.value?.length ?? 0;
        final typingFinished = previous?.value?.isNotEmpty == true &&
            previous!.value!.last.sending &&
            after == before;
        if (after > before || typingFinished) {
          _scheduleScroll();
        }
      },
    );

    final isSending = messages.any((message) => message.sending);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Container(
          padding: const EdgeInsets.fromLTRB(24, 16, 24, 12),
          decoration: BoxDecoration(
            color: colorScheme.surfaceContainerLow,
            border: Border(
              bottom: BorderSide(color: colorScheme.outlineVariant),
            ),
          ),
          child: Row(
            children: <Widget>[
              Icon(Icons.smart_toy_outlined, color: colorScheme.primary),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      'ИИ-агент · ${project.name}',
                      style: theme.textTheme.titleMedium,
                    ),
                    Text(
                      'Отвечает на вопросы и предлагает изменения задач',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                    if (projects.length > 1)
                      DropdownButton<String>(
                        value: projects.any((item) => item.id == project.id)
                            ? project.id
                            : null,
                        isExpanded: true,
                        underline: const SizedBox.shrink(),
                        items: <DropdownMenuItem<String>>[
                          for (final item in projects)
                            DropdownMenuItem<String>(
                              value: item.id,
                              child: Text(
                                '${item.name} (${item.key})',
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                        ],
                        onChanged: (value) {
                          if (value != null) {
                            ref.read(selectedProjectIdProvider.notifier).state =
                                value;
                          }
                        },
                      ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Начать заново',
                icon: const Icon(Icons.restart_alt),
                onPressed: messages.isEmpty ? null : notifier.clear,
              ),
            ],
          ),
        ),
        Expanded(
          child: messages.isEmpty
              ? _EmptyChat(onSuggestion: _submitSuggestion)
              : Stack(
                  children: <Widget>[
                    ListView.builder(
                      controller: _scroll,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 24,
                        vertical: 16,
                      ),
                      itemCount: messages.length,
                      itemBuilder: (context, index) =>
                          _messageTile(context, notifier, messages[index]),
                    ),
                    if (!_atBottom)
                      Positioned(
                        right: 20,
                        bottom: 12,
                        child: FloatingActionButton.small(
                          heroTag: 'agent-chat-down',
                          tooltip: 'К последнему сообщению',
                          onPressed: () {
                            setState(() => _atBottom = true);
                            _scroll.animateTo(
                              _scroll.position.maxScrollExtent,
                              duration: const Duration(milliseconds: 240),
                              curve: Curves.easeOut,
                            );
                          },
                          child: const Icon(Icons.keyboard_arrow_down),
                        ),
                      ),
                  ],
                ),
        ),
        Container(
          padding: EdgeInsets.fromLTRB(
            24,
            12,
            24,
            20 + MediaQuery.viewPaddingOf(context).bottom,
          ),
          decoration: BoxDecoration(
            color: colorScheme.surfaceContainerLow,
            border: Border(
              top: BorderSide(color: colorScheme.outlineVariant),
            ),
          ),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 800),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: <Widget>[
                  Expanded(
                    child: Shortcuts(
                      shortcuts: <LogicalKeySet, Intent>{
                        LogicalKeySet(
                          LogicalKeyboardKey.control,
                          LogicalKeyboardKey.enter,
                        ): const _SendIntent(),
                        LogicalKeySet(
                          LogicalKeyboardKey.meta,
                          LogicalKeyboardKey.enter,
                        ): const _SendIntent(),
                      },
                      child: Actions(
                        actions: <Type, Action<Intent>>{
                          _SendIntent: CallbackAction<_SendIntent>(
                            onInvoke: (_) => _send(),
                          ),
                        },
                        child: TextField(
                          controller: _controller,
                          minLines: 1,
                          maxLines: 5,
                          textCapitalization: TextCapitalization.sentences,
                          textInputAction: TextInputAction.send,
                          onSubmitted: (_) => _send(),
                          decoration: const InputDecoration(
                            hintText:
                                'Спросите о проекте или попросите изменить задачу…',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  IconButton.filled(
                    tooltip: 'Отправить (Ctrl+Enter)',
                    onPressed: isSending || _controller.text.trim().isEmpty
                        ? null
                        : _send,
                    icon: isSending
                        ? SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              valueColor: AlwaysStoppedAnimation<Color>(
                                colorScheme.onPrimary,
                              ),
                            ),
                          )
                        : const Icon(Icons.send_outlined),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _messageTile(
    BuildContext context,
    AgentChatController notifier,
    AgentMessage message,
  ) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isUser = message.isUser;
    final isError = message.error;
    final isTyping = message.sending;
    final bubbleColor = isUser
        ? colorScheme.primaryContainer
        : isError
            ? colorScheme.errorContainer
            : colorScheme.surfaceContainerHighest;
    final foreground = isUser
        ? colorScheme.onPrimaryContainer
        : isError
            ? colorScheme.onErrorContainer
            : colorScheme.onSurface;

    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Row(
        mainAxisAlignment:
            isUser ? MainAxisAlignment.end : MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          if (!isUser) ...[
            CircleAvatar(
              radius: 16,
              backgroundColor: isError
                  ? colorScheme.errorContainer
                  : colorScheme.primaryContainer,
              foregroundColor: isError
                  ? colorScheme.onErrorContainer
                  : colorScheme.onPrimaryContainer,
              child: Icon(
                isError ? Icons.error_outline : Icons.smart_toy_outlined,
                size: 16,
              ),
            ),
            const SizedBox(width: 8),
          ],
          Flexible(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 640),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                decoration: BoxDecoration(
                  color: bubbleColor,
                  borderRadius: BorderRadius.only(
                    topLeft: Radius.circular(isUser ? 18 : 4),
                    topRight: Radius.circular(isUser ? 4 : 18),
                    bottomLeft: const Radius.circular(18),
                    bottomRight: const Radius.circular(18),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Text(
                          isUser ? 'Вы' : 'Агент',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: foreground,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        if (message.time != null) ...[
                          const SizedBox(width: 8),
                          Text(
                            _formatTime(message.time!),
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: foreground,
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 6),
                    if (isTyping)
                      _TypingIndicator(color: foreground)
                    else
                      _messageText(context, message.text, foreground),
                    if (message.plan != null) ...[
                      const SizedBox(height: 12),
                      _PlanCard(
                        plan: message.plan!,
                        status: message.planStatus,
                        isApplying:
                            message.planStatus == AgentPlanStatus.applying,
                        onApply: () => notifier.apply(message.plan!),
                        onCancel: () => notifier.cancel(message.plan!),
                      ),
                    ],
                    if (isError && message.retryText != null) ...[
                      const SizedBox(height: 10),
                      OutlinedButton.icon(
                        onPressed: notifier.isSending
                            ? null
                            : () => notifier.retry(message),
                        icon: const Icon(Icons.refresh, size: 16),
                        label: const Text('Повторить'),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
          if (isUser) const SizedBox(width: 40),
        ],
      ),
    );
  }
}

class _EmptyChat extends StatelessWidget {
  const _EmptyChat({required this.onSuggestion});

  final ValueChanged<String> onSuggestion;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              CircleAvatar(
                radius: 36,
                backgroundColor: colorScheme.primaryContainer,
                foregroundColor: colorScheme.onPrimaryContainer,
                child: const Icon(Icons.smart_toy_outlined, size: 32),
              ),
              const SizedBox(height: 20),
              Text('Чем могу помочь?', style: theme.textTheme.headlineSmall),
              const SizedBox(height: 8),
              Text(
                'Задайте вопрос по проекту или опишите изменение — агент '
                'предложит план, а вы решите, применять его или нет.',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 24),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: <Widget>[
                  for (final suggestion in _suggestions)
                    ActionChip(
                      avatar: const Icon(Icons.auto_awesome_outlined, size: 16),
                      label: Text(suggestion),
                      onPressed: () => onSuggestion(suggestion),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PlanCard extends StatelessWidget {
  const _PlanCard({
    required this.plan,
    required this.status,
    required this.isApplying,
    required this.onApply,
    required this.onCancel,
  });

  final AgentPlan plan;
  final AgentPlanStatus status;
  final bool isApplying;
  final VoidCallback onApply;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final resolved = status == AgentPlanStatus.applied ||
        status == AgentPlanStatus.cancelled;

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colorScheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(
                Icons.auto_awesome_outlined,
                size: 18,
                color: colorScheme.primary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Предложенные изменения · ${plan.operations.length}',
                  style: theme.textTheme.titleSmall,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          for (final operation in plan.operations)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Icon(
                    _toolIcon(operation.tool),
                    size: 16,
                    color: colorScheme.primary,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      operation.preview,
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                ],
              ),
            ),
          if (plan.expiresAt.year > 2000)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text(
                'Действует до ${_formatTime(plan.expiresAt)}',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              FilledButton.icon(
                onPressed: resolved || isApplying ? null : onApply,
                icon: isApplying
                    ? SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          valueColor: AlwaysStoppedAnimation<Color>(
                            colorScheme.onPrimary,
                          ),
                        ),
                      )
                    : Icon(
                        status == AgentPlanStatus.applied
                            ? Icons.check
                            : Icons.check_circle_outline,
                        size: 16,
                      ),
                label: Text(
                  status == AgentPlanStatus.applied
                      ? 'Применено'
                      : isApplying
                          ? 'Применяем…'
                          : 'Подтвердить',
                ),
              ),
              OutlinedButton.icon(
                onPressed: resolved || isApplying ? null : onCancel,
                icon: const Icon(Icons.cancel_outlined, size: 16),
                label: Text(
                  status == AgentPlanStatus.cancelled ? 'Отменено' : 'Отменить',
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _TypingIndicator extends StatefulWidget {
  const _TypingIndicator({required this.color});

  final Color color;

  @override
  State<_TypingIndicator> createState() => _TypingIndicatorState();
}

class _TypingIndicatorState extends State<_TypingIndicator>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1200),
  )..repeat();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        for (var i = 0; i < 3; i++)
          AnimatedBuilder(
            animation: _controller,
            builder: (context, child) {
              final phase = (_controller.value - i * 0.2) % 1.0;
              final wave =
                  (1 - (phase - 0.5).abs() * 2).clamp(0.0, 1.0).toDouble();
              return Transform.scale(
                scale: 0.6 + 0.4 * wave,
                child: Container(
                  width: 7,
                  height: 7,
                  margin: const EdgeInsets.only(right: 5),
                  decoration: BoxDecoration(
                    color: widget.color,
                    shape: BoxShape.circle,
                  ),
                ),
              );
            },
          ),
      ],
    );
  }
}

class _SendIntent extends Intent {
  const _SendIntent();
}

Widget _messageText(BuildContext context, String text, Color foreground) {
  final baseStyle =
      (Theme.of(context).textTheme.bodyMedium ?? const TextStyle()).copyWith(
    color: foreground,
  );
  final boldStyle = baseStyle.copyWith(fontWeight: FontWeight.w700);
  final spans = <TextSpan>[];
  final lines = text.split('\n');
  for (var i = 0; i < lines.length; i++) {
    if (i > 0) {
      spans.add(const TextSpan(text: '\n'));
    }
    final trimmed = lines[i].trimLeft();
    final isBullet = trimmed.startsWith('* ') || trimmed.startsWith('- ');
    final content = isBullet ? trimmed.substring(2) : lines[i];
    if (isBullet) {
      spans.add(const TextSpan(text: '• '));
    }
    spans.addAll(_inlineSpans(content, baseStyle, boldStyle));
  }
  return SelectableText.rich(
    TextSpan(children: spans, style: baseStyle),
  );
}

List<TextSpan> _inlineSpans(String text, TextStyle normal, TextStyle bold) {
  final result = <TextSpan>[];
  final regex = RegExp(r'\*\*(.+?)\*\*|__(.+?)__');
  var start = 0;
  for (final match in regex.allMatches(text)) {
    if (match.start > start) {
      result.add(
        TextSpan(text: text.substring(start, match.start), style: normal),
      );
    }
    result.add(
      TextSpan(text: match.group(1) ?? match.group(2) ?? '', style: bold),
    );
    start = match.end;
  }
  if (start < text.length) {
    result.add(TextSpan(text: text.substring(start), style: normal));
  }
  return result;
}

IconData _toolIcon(String tool) => switch (tool) {
      'create_task' => Icons.add_task_outlined,
      'update_task' => Icons.edit_outlined,
      'change_task_status' => Icons.swap_horiz_outlined,
      _ => Icons.tune_outlined,
    };

String _formatTime(DateTime time) {
  final local = time.toLocal();
  return '${local.hour.toString().padLeft(2, '0')}:'
      '${local.minute.toString().padLeft(2, '0')}';
}
