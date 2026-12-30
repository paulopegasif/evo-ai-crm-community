# frozen_string_literal: true

module Tasks
  # Copia uma tarefa recorrente para a próxima data da regra, com propriedades e subtarefas.
  class Occurrence
    COPIED = %w[space_id project_id priority_id pipeline_item_id requester_id title body task_type
                estimate_hours custom_fields all_day template_id].freeze

    def initialize(task)
      @task = task
      @rule = RecurrenceRule.new(task.recurrence)
    end

    def create_next
      anchor = (@task.due_date || @task.start_date || @task.completed_at || Time.current)
      next_date = @rule.next_after(anchor.to_date)
      return nil if next_date.nil?

      shift = (next_date - anchor.to_date).days
      ::Task.transaction do
        copy = build_copy(@task, shift, parent: nil)
        copy.recurrence = @task.recurrence
        copy.recurrence_source_id = @task.id
        copy.save!
        copy.assignee_ids = @task.assignee_ids
        copy_subtasks(@task, copy, shift)
        copy
      end
    end

    private

    def build_copy(source, shift, parent:)
      ::Task.new(source.attributes.slice(*COPIED)).tap do |t|
        t.parent_task = parent
        t.created_by_id = source.created_by_id
        t.status = source.space.default_status
        t.due_date = source.due_date && (source.due_date + shift)
        t.start_date = source.start_date && (source.start_date + shift)
        t.position = source.position
      end
    end

    def copy_subtasks(source, parent_copy, shift)
      source.subtasks.each do |sub|
        child = build_copy(sub, shift, parent: parent_copy)
        child.save!
        child.assignee_ids = sub.assignee_ids
        copy_subtasks(sub, child, shift)
      end
    end
  end
end
