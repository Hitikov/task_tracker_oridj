import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/api_error.dart';
import '../models/agent_plan.dart';
import '../models/project.dart';
import '../state/agent_providers.dart';
import '../state/members_providers.dart';
import '../widgets/section_placeholder.dart';

class AgentPage extends ConsumerStatefulWidget {
  const AgentPage({super.key});

  @override
  ConsumerState<AgentPage> createState() => _AgentPageState();
}

class _AgentPageState extends ConsumerState<AgentPage> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final Project? project = ref.watch(selectedProjectProvider);
    if (project == null) {
      return const SectionPlaceholder(
        icon: Icons.smart_toy_outlined,
        title: 'ИИ-агент',
        description: 'Сначала выберите проект — агент создаёт и изменяет '
            'задачи внутри выбранного проекта.',
      );
    }

    final state = ref.watch(agentControllerProvider(project.id));
    final plan = state.value;

    return ListView(
      padding: const EdgeInsets.all(24),
      children: <Widget>[
        Text(
          'ИИ-агент проекта ${project.key}',
          style: Theme.of(context).textTheme.headlineSmall,
        ),
        const SizedBox(height: 8),
        const Text(
          'Опишите задачу на русском языке. Агент предложит изменения, '
          'и только после вашего подтверждения сохранит их.',
        ),
        const SizedBox(height: 20),
        TextField(
          controller: _controller,
          maxLines: 4,
          enabled: !state.isLoading,
          decoration: const InputDecoration(
            labelText: 'Запрос',
            hintText:
                'Например: создай задачу «Исправить вход» с высоким приоритетом',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        FilledButton.icon(
          onPressed: state.isLoading
              ? null
              : () => ref
                  .read(agentControllerProvider(project.id).notifier)
                  .preview(_controller.text),
          icon: const Icon(Icons.auto_awesome_outlined),
          label: const Text('Предложить изменения'),
        ),
        const SizedBox(height: 24),
        if (state.isLoading) const LinearProgressIndicator(),
        if (state.hasError)
          Card(
            color: Theme.of(context).colorScheme.errorContainer,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Text(_message(state.error)),
            ),
          ),
        if (plan != null && !plan.isApplied)
          _buildPreview(context, project.id, plan),
        if (plan != null && plan.isApplied)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                'Изменения применены. Задачи обновлены в Backlog и на доске.',
                style: TextStyle(color: Theme.of(context).colorScheme.primary),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildPreview(BuildContext context, String projectId, AgentPlan plan) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          'Предложенные изменения',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        for (final operation in plan.operations)
          ListTile(
            leading: const Icon(Icons.edit_outlined),
            title: Text(operation.preview),
            subtitle: Text(operation.tool),
          ),
        const SizedBox(height: 12),
        Row(
          children: <Widget>[
            FilledButton.icon(
              onPressed: () =>
                  ref.read(agentControllerProvider(projectId).notifier).apply(),
              icon: const Icon(Icons.check_circle_outline),
              label: const Text('Подтвердить и сохранить'),
            ),
            const SizedBox(width: 12),
            OutlinedButton.icon(
              onPressed: () {
                ref.read(agentControllerProvider(projectId).notifier).reset();
                _controller.clear();
              },
              icon: const Icon(Icons.cancel_outlined),
              label: const Text('Отменить'),
            ),
          ],
        ),
      ],
    );
  }

  String _message(Object? error) {
    if (error is ApiException) {
      return error.message;
    }
    return 'Не удалось получить предложение агента. '
        'Проверьте подключение к локальной модели.';
  }
}
