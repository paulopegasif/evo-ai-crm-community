# frozen_string_literal: true

# Serialização da API legada das tarefas de card (D9): mesmo JSON de antes da migração
# para o sistema de tarefas, mais alguns campos novos (space_id, reference, assignees).
#
#   PipelineTaskSerializer.serialize(task, include_parent: true, include_subtasks: true)
module PipelineTaskSerializer
  extend self

  def legacy_status(task)
    case task.status_category
    when 'done' then 'completed'
    when 'cancelled' then 'cancelled'
    else task.overdue? ? 'overdue' : 'pending'
    end
  end

  # rubocop:disable Metrics/AbcSize, Metrics/MethodLength
  def serialize(task, include_pipeline_item: false, include_parent: false, include_subtasks: false)
    assignees = task.assignees.to_a
    subtasks = task.subtasks.to_a
    result = {
      id: task.id,
      pipeline_item_id: task.pipeline_item_id,
      space_id: task.space_id,
      reference: task.reference,
      title: task.title,
      description: task.body_text,
      task_type: task.task_type,
      status: legacy_status(task),
      status_id: task.status_id,
      status_name: task.status&.name,
      status_category: task.status_category,
      priority: task.priority&.key || 'low',
      due_date: task.due_date&.iso8601,
      assigned_to_id: assignees.first&.id,
      completed_at: task.completed_at&.iso8601,
      created_at: task.created_at&.iso8601,
      updated_at: task.updated_at&.iso8601,

      parent_task_id: task.parent_task_id,
      position: task.position,
      depth: task.depth,
      is_root: task.root_task?,
      has_subtasks: subtasks.any?,
      subtask_count: subtasks.size,
      completion_percentage: completion(task, subtasks),

      overdue: task.overdue?,
      due_soon: task.due_soon?,
      days_until_due: task.days_until_due,
      hours_until_due: task.due_date ? ((task.due_date - Time.current) / 1.hour).round(1) : nil,

      created_by: UserSerializer.serialize(task.created_by),
      assigned_to: assignees.first ? UserSerializer.serialize(assignees.first) : nil,
      assignees: assignees.map { |u| UserSerializer.serialize(u) },
      metadata: task.metadata
    }

    if include_parent && task.parent_task.present?
      result[:parent_task] = {
        id: task.parent_task.id,
        title: task.parent_task.title,
        status: legacy_status(task.parent_task),
        due_date: task.parent_task.due_date&.iso8601
      }
    end

    result[:subtasks] = subtasks.map { |s| serialize(s, include_subtasks: true) } if include_subtasks && subtasks.any?
    result[:pipeline_item] = PipelineItemSerializer.serialize(task.pipeline_item) if include_pipeline_item && task.pipeline_item

    result.compact
  end
  # rubocop:enable Metrics/AbcSize, Metrics/MethodLength

  def serialize_collection(tasks, **options)
    return [] unless tasks

    tasks.map { |task| serialize(task, **options) }
  end

  private

  def completion(task, subtasks)
    return 100 if task.category_done?

    counted = subtasks.reject(&:category_cancelled?)
    return 0 if counted.empty?

    ((counted.count(&:category_done?).to_f / counted.size) * 100).round
  end
end
