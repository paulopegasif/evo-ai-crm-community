# frozen_string_literal: true

module Tasks
  # Grava o histórico da tarefa (D7) a partir de saved_changes e das mudanças de junção.
  module ActivityRecorder
    TRACKED = %w[title status_id priority_id project_id space_id due_date start_date estimate_hours
                 requester_id parent_task_id custom_fields recurrence pipeline_item_id].freeze

    module_function

    def created(task, actor)
      Tasks::Activity.create!(task: task, actor: actor, action: 'created', changes_data: {}, created_at: Time.current)
    end

    def updated(task, actor, changes)
      diff = changes.slice(*TRACKED)
      return if diff.empty?

      payload = diff.to_h { |attr, (from, to)| [attr, { 'from' => describe(attr, from), 'to' => describe(attr, to) }] }
      Tasks::Activity.create!(task: task, actor: actor, action: 'updated', changes_data: payload, created_at: Time.current)
    end

    def record(task, actor, action, data = {})
      Tasks::Activity.create!(task: task, actor: actor, action: action, changes_data: data, created_at: Time.current)
    end

    def describe(attr, value)
      return nil if value.nil?

      case attr
      when 'status_id' then Tasks::Status.find_by(id: value)&.then { |s| { 'id' => s.id, 'name' => s.name } }
      when 'priority_id' then Tasks::Priority.find_by(id: value)&.then { |p| { 'id' => p.id, 'name' => p.name } }
      when 'project_id' then Tasks::Project.find_by(id: value)&.then { |p| { 'id' => p.id, 'name' => p.name } }
      when 'space_id' then Tasks::Space.find_by(id: value)&.then { |s| { 'id' => s.id, 'name' => s.name } }
      when 'requester_id' then User.find_by(id: value)&.then { |u| { 'id' => u.id, 'name' => u.name } }
      when 'parent_task_id' then ::Task.find_by(id: value)&.then { |t| { 'id' => t.id, 'title' => t.title } }
      when 'due_date', 'start_date' then value.respond_to?(:iso8601) ? value.iso8601 : value
      else value
      end
    end
  end
end
