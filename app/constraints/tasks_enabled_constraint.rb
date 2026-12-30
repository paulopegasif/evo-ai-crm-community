# frozen_string_literal: true

# Só casa as rotas api/v1/tasks/* com TASKS_ENABLED ligada; desligada, a resposta é 404.
class TasksEnabledConstraint
  def self.matches?(_request)
    Tasks::Feature.enabled?
  end
end
