# frozen_string_literal: true

module Tasks
  # Cria a próxima ocorrência de uma tarefa recorrente que foi concluída ou cancelada (D11).
  # Idempotente: o índice único em recurrence_source_id garante uma única próxima.
  class RecurrenceJob < ApplicationJob
    queue_as :default

    def perform(task_id)
      task = ::Task.includes(:assignees, subtasks: :assignees).find_by(id: task_id)
      return if task.nil? || task.open? || task.recurrence.blank?
      return if ::Task.exists?(recurrence_source_id: task.id)

      Tasks::Occurrence.new(task).create_next
    rescue ActiveRecord::RecordNotUnique
      nil
    end
  end
end
