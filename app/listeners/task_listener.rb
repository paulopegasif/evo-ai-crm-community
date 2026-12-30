# frozen_string_literal: true

# Eventos `task.*` do sistema de tarefas (todas as tarefas, com ou sem card).
class TaskListener < BaseListener
  def task_status_changed(event)
    task, actor = extract(event)
    return if task.nil?

    Tasks::Notifier.status_changed(task, actor)
    Tasks::RecurrenceJob.perform_later(task.id) if task.closed? && task.recurrence.present?
  end

  private

  def extract(event)
    data = event.respond_to?(:data) ? event.data : event
    [data[:task], data[:actor]]
  end
end
