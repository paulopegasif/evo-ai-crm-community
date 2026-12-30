# frozen_string_literal: true

# Gestão de tarefas e projetos (change gestao-tarefas-projetos). Tabelas com prefixo `task_`.
# O modelo da tarefa em si é o `::Task` (tabela `tasks`).
module Tasks
  def self.table_name_prefix
    'task_'
  end

  # Grupos de status (D2). Os valores 0..2 coincidem com o enum legado de pipeline_tasks.
  CATEGORIES = { todo: 0, done: 1, cancelled: 2, in_progress: 4 }.freeze
  OPEN_CATEGORIES = [0, 4].freeze
  CLOSED_CATEGORIES = [1, 2].freeze
end
