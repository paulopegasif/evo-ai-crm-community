# frozen_string_literal: true

# Compatibilidade: os jobs de lembrete/atraso e integrações antigas chamam este serviço.
# A entrega fica com Tasks::Notifier (vários responsáveis).
class PipelineTasks::NotificationService
  def initialize(task:, notification_type:)
    @task = task
    @notification_type = notification_type.to_s
  end

  def perform
    return if @task.closed?

    case @notification_type
    when 'pipeline_task_due_soon' then Tasks::Notifier.due_soon(@task)
    when 'pipeline_task_overdue' then Tasks::Notifier.overdue(@task)
    when 'pipeline_task_assigned' then @task.assignees.each { |u| Tasks::Notifier.assigned(@task, u, nil) }
    when 'pipeline_task_completed' then Tasks::Notifier.status_changed(@task, nil)
    end
  end
end
