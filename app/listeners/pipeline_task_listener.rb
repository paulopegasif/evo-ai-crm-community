class PipelineTaskListener < BaseListener
  def pipeline_task_created(event)
    task = extract_task(event)

    return unless task

    # Notificação de atribuição: Tasks::Assignee (after_create_commit) → Tasks::Notifier.
    # Dispatch webhook event
    dispatch_webhook_event('pipeline_task.created', task)
  end

  def pipeline_task_completed(event)
    task = extract_task(event)

    return unless task

    # Notificação aos seguidores: TaskListener#task_status_changed.
    # Dispatch webhook event
    dispatch_webhook_event('pipeline_task.completed', task)
  end

  def pipeline_task_overdue(event)
    task = extract_task(event)

    return unless task

    # Notification already sent in job
    # Just dispatch webhook
    dispatch_webhook_event('pipeline_task.overdue', task)
  end

  def pipeline_task_updated(event)
    task = extract_task(event)

    return unless task

    # Dispatch webhook event
    dispatch_webhook_event('pipeline_task.updated', task)
  end

  def pipeline_task_cancelled(event)
    task = extract_task(event)

    return unless task

    # Dispatch webhook event
    dispatch_webhook_event('pipeline_task.cancelled', task)
  end

  private

  def extract_task(event)
    # Handle both Wisper (Hash) and EventDispatcher (Events::Base) formats
    if event.respond_to?(:data)
      # EventDispatcher format - Events::Base object
      event.data[:task]
    else
      # Wisper format - Hash
      event[:task] || event['task']
    end
  end

  def dispatch_webhook_event(event_name, task)
    payload = {
      event: event_name,
      task_id: task.id,
      pipeline_item_id: task.pipeline_item_id,
      title: task.title,
      task_type: task.task_type,
      status: PipelineTaskSerializer.legacy_status(task),
      priority: task.priority&.key,
      due_date: task.due_date,
      assigned_to_id: task.assignees.first&.id,
      assignee_ids: task.assignees.map(&:id),
      space_id: task.space_id,
      reference: task.reference,
      created_at: task.created_at,
      completed_at: task.completed_at
    }

    WebhookJob.perform_later(nil, event_name, payload)
  rescue StandardError => e
    Rails.logger.error "[PipelineTaskListener] Error dispatching webhook: #{e.message}"
    Sentry.capture_exception(e) if defined?(Sentry)
  end
end
