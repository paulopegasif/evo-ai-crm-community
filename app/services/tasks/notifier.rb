# frozen_string_literal: true

module Tasks
  # Notificações do sistema de tarefas (D7). Usa a central de notificações do CRM
  # (Notification → push/e-mail conforme as preferências) e o mailer de tarefas.
  # Nunca notifica o próprio autor da ação.
  module Notifier
    module_function

    def assigned(task, user, actor)
      return if user.blank? || user.id == actor&.id || task.closed?

      deliver(task, user, :pipeline_task_assigned, actor)
      mail(:task_assigned, task, user)
    end

    def due_soon(task)
      task.assignees.each do |user|
        deliver(task, user, :pipeline_task_due_soon, nil)
        mail(:task_due_soon, task, user)
      end
    end

    def overdue(task)
      task.assignees.each do |user|
        deliver(task, user, :pipeline_task_overdue, nil)
        mail(:task_overdue, task, user)
      end
    end

    # Mudança de status: seguidores (menos o autor); conclusão usa o tipo "concluída".
    def status_changed(task, actor)
      type = task.category_done? ? :pipeline_task_completed : :task_status_changed
      recipients(task, actor).each { |user| deliver(task, user, type, actor) }
      unblocked(task) if task.closed?
    end

    def commented(comment, actor)
      task = comment.task
      ids = recipients(task, actor).map(&:id)
      ids |= [comment.parent.author_id].compact if comment.parent && comment.parent.author_id != actor&.id
      User.where(id: ids).find_each { |user| deliver(task, user, :task_commented, actor, secondary: comment) }
    end

    def mentioned(task, user, actor, source)
      return if user.blank? || user.id == actor&.id

      deliver(task, user, :task_mentioned, actor, secondary: source.is_a?(Tasks::Comment) ? source : nil)
    end

    # Tarefas que esta bloqueava e ficaram livres: avisa os responsáveis delas.
    def unblocked(task)
      task.blocking.includes(:assignees).find_each do |blocked|
        next if blocked.closed? || blocked.blocked?

        blocked.assignees.each { |user| deliver(blocked, user, :task_unblocked, nil) }
      end
    end

    def recipients(task, actor)
      scope = task.followers
      scope = scope.where.not(id: actor.id) if actor
      scope.to_a
    end

    def deliver(task, user, type, _actor, secondary: nil)
      Notification.create!(user: user, notification_type: type, primary_actor: task,
                           secondary_actor: secondary || task.pipeline_item)
    rescue StandardError => e
      Rails.logger.error("[Tasks::Notifier] #{type} for task #{task.id}: #{e.message}")
    end

    def mail(method, task, user)
      return if user.email.blank?

      PipelineTaskMailer.public_send(method, task, user).deliver_later
    rescue StandardError => e
      Rails.logger.error("[Tasks::Notifier] mail #{method} for task #{task.id}: #{e.message}")
    end
  end
end
