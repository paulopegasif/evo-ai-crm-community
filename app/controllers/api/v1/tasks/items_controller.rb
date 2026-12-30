# frozen_string_literal: true

# Tarefas (tasks/task-items). Listagem via Tasks::Query (D10).
class Api::V1::Tasks::ItemsController < Api::V1::Tasks::BaseController
  def index
    scope = ::Task.all
    scope = scope.where(space_id: params[:space_id]) if params[:space_id].present?
    scope = scope.where(project_id: params[:project_id]) if params[:project_id].present?
    query = Tasks::Query.new(user: Current.user, scope: scope, params: query_params)
    render_tasks(query.results.to_a, total: query.total, page: query.page, per_page: query.per_page)
  end

  def show
    render_task(find_task!(params[:id]))
  end

  def create
    space = find_space!(params.require(:task).require(:space_id))
    require_role!(space, :member)
    task = if params.dig(:task, :template_id).present?
             template = space.templates.where(kind: :task).find(params.dig(:task, :template_id))
             result = Tasks::TemplateInstantiator.new(template, Current.user).instantiate_task(task_params.except('space_id'))
             @warnings = result.warnings
             Tasks::TaskWriter.new(Current.user).update(result.record, task_params.slice('assignee_ids', 'due_date'))
           else
             Tasks::TaskWriter.new(Current.user).create(space: space, params: task_params.except('space_id'))
           end
    render_task(task, status: :created)
  rescue ActiveRecord::RecordInvalid => e
    unprocessable(e.record)
  end

  def update
    task = find_task!(params[:id])
    require_task_edit!(task)
    attrs = task_params
    attrs = attrs.slice('status_id', 'status_category', 'lock_version') if access.role_for(task.space) == :guest
    if closing_with_open_subtasks?(task, attrs) && params[:confirm] != 'true'
      return unprocessable('a tarefa tem subtarefas abertas', details: { open_subtasks: open_descendants(task).size,
                                                                          requires_confirmation: true })
    end

    Tasks::TaskWriter.new(Current.user).update(task, attrs)
    close_descendants!(task) if task.category_done? && params[:confirm] == 'true'
    render_task(task)
  rescue ActiveRecord::RecordInvalid => e
    unprocessable(e.record)
  end

  def destroy
    task = find_task!(params[:id])
    authorize task, :destroy?, policy_class: TaskPolicy
    if task.has_subtasks? && params[:confirm] != 'true'
      return unprocessable('a tarefa tem subtarefas', details: { subtask_count: task.descendants.size, requires_confirmation: true })
    end

    task.destroy!
    success_response(data: { deleted: true })
  end

  # Conclui com confirmação quando há subtarefas abertas (tasks/task-items "Subtarefas").
  def complete
    task = find_task!(params[:id])
    require_task_edit!(task)
    if open_descendants(task).any? && params[:confirm] != 'true'
      return unprocessable('a tarefa tem subtarefas abertas', details: { open_subtasks: open_descendants(task).size,
                                                                          requires_confirmation: true })
    end
    if task.blocked? && params[:confirm_blocked] != 'true'
      return unprocessable('a tarefa está bloqueada', details: { blocked: true, requires_confirmation: true })
    end

    task.complete!(Current.user)
    render_task(task)
  end

  def subtasks
    task = find_task!(params[:id])
    children = access.visible_tasks(task.subtasks).includes(*task_includes).order(:position).to_a
    render_tasks(children)
  end

  # Mover na hierarquia ({ parent_task_id, position }) ou entre projetos ({ project_id }).
  def move
    task = find_task!(params[:id])
    require_task_edit!(task)
    if params.key?(:parent_task_id)
      parent_id = params[:parent_task_id].presence
      if parent_id
        parent = find_task!(parent_id)
        return unprocessable('a tarefa-mãe precisa estar no mesmo espaço') if parent.space_id != task.space_id
      end
      return unprocessable(task) unless task.move_to_parent(parent_id, params[:position]&.to_i)
    end
    if params.key?(:project_id)
      Tasks::TaskWriter.new(Current.user).update(task, { 'project_id' => params[:project_id].presence })
      task.descendants.each { |d| d.update!(project_id: task.project_id) }
    end
    render_task(task.reload)
  end

  def reorder
    task = find_task!(params[:id])
    require_task_edit!(task)
    task.move_to_position(params.require(:position).to_i)
    render_task(task)
  end

  def follow
    task = find_task!(params[:id])
    task.follow!(Current.user)
    render_task(task)
  end

  def unfollow
    task = find_task!(params[:id])
    task.followings.where(user_id: Current.user.id).delete_all
    render_task(task)
  end

  # Edição em lote: { ids: [...], changes: { status_id, priority_id, assignee_ids, project_id } }.
  def bulk
    ids = Array(params.require(:ids)).first(500)
    changes = params.require(:changes).permit(:status_id, :status_category, :priority_id, :project_id, :due_date,
                                              assignee_ids: []).to_h
    tasks = access.visible_tasks(::Task.where(id: ids)).to_a
    writer = Tasks::TaskWriter.new(Current.user)
    updated = []
    errors = []
    tasks.each do |task|
      next errors << { id: task.id, error: 'sem permissão' } unless access.can_edit_task?(task)

      writer.update(task, changes)
      updated << task.id
    rescue ActiveRecord::RecordInvalid, Tasks::TaskWriter::Error => e
      errors << { id: task.id, error: e.message }
    end
    success_response(data: { updated: updated, errors: errors })
  end

  private

  def query_params
    params.to_unsafe_h.slice('q', 'include_subtasks', 'page', 'per_page', 'filters', 'sort')
  end

  def task_params
    raw = permitted_json(:task) || {}
    raw.slice('space_id', 'title', 'task_type', 'start_date', 'due_date', 'all_day', 'estimate_hours', 'custom_fields',
              'requester_id', 'priority_id', 'project_id', 'status_id', 'status_category', 'parent_task_id', 'position',
              'recurrence', 'body', 'description', 'assignee_ids', 'lock_version', 'confirm_discard_fields', 'template_id')
       .except('template_id')
  end

  def open_descendants(task)
    task.descendants.select(&:open?)
  end

  def closing_with_open_subtasks?(task, attrs)
    target = if attrs['status_id'].present?
               task.space.statuses.find_by(id: attrs['status_id'])&.category
             elsif attrs['status_category'].present?
               attrs['status_category'].to_s
             end
    target == 'done' && task.open? && open_descendants(task).any?
  end

  def close_descendants!(task)
    done = task.space.default_status_for_category(:done)
    open_descendants(task).each do |d|
      d.actor = Current.user
      d.update!(status: done)
    end
  end
end
