# frozen_string_literal: true

module Tasks
  # Cria tarefa(s) ou projeto a partir de um template (D11), tudo numa transação.
  #
  # payload de template de tarefa:
  #   { "task" => { "title", "body", "status_id", "priority_id", "assignee_ids", "estimate_hours",
  #                 "custom_fields", "due_in_days", "start_in_days", "subtasks" => [ ...mesmo formato ] } }
  # payload de template de projeto:
  #   { "project" => { "name", "body", "priority_id", "owner_id", "duration_days", "custom_fields" },
  #     "tasks" => [ { ...tarefa..., "key" => "gravacao", "blocked_by" => ["outra_key"] } ] }
  class TemplateInstantiator
    Result = Struct.new(:record, :warnings)

    def initialize(template, user)
      @template = template
      @space = template.space
      @user = user
      @warnings = []
      @by_key = {}
    end

    def instantiate_task(overrides = {})
      overrides = overrides.to_h.stringify_keys
      spec = @template.payload['task'].to_h.merge(overrides.except('subtasks'))
      base = Time.current
      task = nil
      ::Task.transaction do
        task = build_task(spec, base, parent: nil, project: project_from(overrides))
      end
      Result.new(task, @warnings)
    end

    def instantiate_project(overrides = {})
      overrides = overrides.to_h.stringify_keys
      pspec = @template.payload['project'].to_h.merge(overrides.slice('name', 'owner_id', 'start_date'))
      start = overrides['start_date'].present? ? Date.parse(overrides['start_date'].to_s) : Date.current
      project = nil
      ::Task.transaction do
        project = @space.projects.create!(
          name: pspec['name'].presence || @template.name, body: pspec['body'], priority_id: pspec['priority_id'],
          owner_id: pspec['owner_id'], start_date: start,
          due_date: pspec['duration_days'].present? ? start + pspec['duration_days'].to_i : nil,
          custom_fields: pspec['custom_fields'] || {}, created_by: @user
        )
        Array(@template.payload['tasks']).each do |tspec|
          build_task(tspec.to_h, start.in_time_zone.beginning_of_day, parent: nil, project: project)
        end
        link_dependencies!
      end
      Result.new(project, @warnings)
    end

    private

    def project_from(overrides)
      return nil if overrides['project_id'].blank?

      @space.projects.find(overrides['project_id'])
    end

    def build_task(spec, base, parent:, project:)
      task = ::Task.new(
        space: @space, project: project, parent_task: parent, created_by: @user, actor: @user, template: @template,
        title: spec['title'].presence || @template.name, body: spec['body'],
        status_id: valid_id(@space.statuses.where(scope: :task), spec['status_id']),
        priority_id: valid_id(@space.priorities, spec['priority_id']),
        estimate_hours: spec['estimate_hours'], custom_fields: spec['custom_fields'] || {},
        start_date: offset(base, spec['start_in_days']), due_date: offset(base, spec['due_in_days']),
        all_day: spec['due_in_days'].present?
      )
      task.save!
      assign_people(task, spec['assignee_ids'])
      @by_key[spec['key'].to_s] = [task, Array(spec['blocked_by'])] if spec['key'].present?
      Array(spec['subtasks']).each { |sub| build_task(sub.to_h, base, parent: task, project: project) }
      task
    end

    def valid_id(scope, id)
      id.present? && scope.exists?(id: id) ? id : nil
    end

    def offset(base, days)
      return nil if days.blank?

      (base + days.to_i.days).end_of_day
    end

    def assign_people(task, ids)
      Array(ids).compact_blank.each do |uid|
        user = User.find_by(id: uid)
        if user && Tasks::Access.new(user).can_view_space?(@space)
          task.assignments.create!(user: user)
        else
          @warnings << { code: 'assignee_without_access', user_id: uid, task: task.title }
        end
      end
    end

    def link_dependencies!
      @by_key.each_value do |task, blocked_by|
        blocked_by.each do |key|
          blocker = @by_key[key.to_s]&.first
          raise ActiveRecord::RecordInvalid, task if blocker.nil?

          Tasks::Dependency.create!(blocker: blocker, blocked: task, created_by_id: @user.id)
        end
      end
    end
  end
end
