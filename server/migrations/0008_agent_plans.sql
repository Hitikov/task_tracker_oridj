-- Этап 8: ИИ-агент для создания и изменения задач.
--
-- Планы создаются моделью и существуют до явного подтверждения пользователя.
-- Аудит фиксирует каждое применённое действие, но не содержит текст запроса
-- пользователя: промпт может включать персональные данные.

CREATE TABLE IF NOT EXISTS agent_plans (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  project_id UUID REFERENCES projects(id) ON DELETE CASCADE,
  message TEXT NOT NULL,
  operations JSONB NOT NULL,
  status TEXT NOT NULL DEFAULT 'pending'
    CHECK (status IN ('pending', 'applied', 'cancelled', 'failed')),
  result JSONB,
  expires_at TIMESTAMPTZ NOT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_agent_plans_user_id
  ON agent_plans (user_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_agent_plans_expires_at
  ON agent_plans (expires_at);

CREATE TABLE IF NOT EXISTS agent_operations (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  plan_id UUID NOT NULL REFERENCES agent_plans(id) ON DELETE CASCADE,
  user_id UUID NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
  project_id UUID REFERENCES projects(id) ON DELETE SET NULL,
  tool TEXT NOT NULL,
  target_task_id UUID REFERENCES tasks(id) ON DELETE SET NULL,
  status TEXT NOT NULL CHECK (status IN ('success', 'failed')),
  error_code TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_agent_operations_plan_id
  ON agent_operations (plan_id, created_at);
CREATE INDEX IF NOT EXISTS idx_agent_operations_user_id
  ON agent_operations (user_id, created_at DESC);
