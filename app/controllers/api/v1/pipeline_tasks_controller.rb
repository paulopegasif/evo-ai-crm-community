# API legada das tarefas de card de pipeline (D9). Servida pelo modelo Task no espaço padrão
# "Comercial", com o mesmo JSON de antes. Não depende de TASKS_ENABLED.
class Api::V1::PipelineTasksController < Api::V1::BaseController
  LEGACY_INCLUDES = [:created_by, :assignees, :status, :priority, :space, :parent_task,
                     { subtasks: [:assignees, :status, :priority, :space, :created_by,
                                  { subtasks: %i[assignees status priority space created_by subtasks] }] }].freeze

  before_action :set_pipeline_item, only: [:index, :create]
  before_action :set_task, only: [:show, :update, :destroy, :complete, :cancel, :reopen, :add_subtask, :move, :reorder]
  before_action :authorize_task, only: [:update, :destroy, :complete, :cancel, :reopen, :add_subtask, :move, :reorder]

  def index
    @tasks = tasks_scope.includes(*LEGACY_INCLUDES).order(:position, :created_at)
    
    # Filter by hierarchy level
    if params[:hierarchy].present?
      case params[:hierarchy]
      when 'all'
        # Include all tasks with hierarchy
      else
        # Default: only root tasks
        @tasks = @tasks.root_tasks
      end
    else
      @tasks = @tasks.root_tasks # Default to root tasks only
    end
    
    @tasks = apply_filters(@tasks)
    
    success_response(
      data: PipelineTaskSerializer.serialize_collection(@tasks, include_subtasks: true),
      message: 'Pipeline tasks retrieved successfully'
    )
  end

  def show
    success_response(
      data: PipelineTaskSerializer.serialize(
        @task,
        include_pipeline_item: true,
        include_parent: true,
        include_subtasks: true
      ),
      message: 'Pipeline task retrieved successfully'
    )
  end

  def create
    space = Tasks::Space.default_space
    @task = @pipeline_item.tasks.new(legacy_attrs(space).merge(space: space))
    @task.task_type ||= 'call'
    authorize @task, policy_class: PipelineTaskPolicy unless service_authenticated?
    @task.created_by = Current.user
    @task.actor = Current.user

    if @task.save
      success_response(
        data: PipelineTaskSerializer.serialize(@task.reload, include_parent: true),
        message: 'Pipeline task created successfully',
        status: :created
      )
    else
      error_response(
        ApiErrorCodes::VALIDATION_ERROR,
        'Task validation failed',
        details: @task.errors
      )
    end
  end

  def update
    @task.actor = Current.user
    if @task.update(legacy_attrs(@task.space))
      success_response(
        data: PipelineTaskSerializer.serialize(@task.reload, include_parent: true, include_subtasks: true),
        message: 'Pipeline task updated successfully'
      )
    else
      error_response(
        ApiErrorCodes::VALIDATION_ERROR,
        'Task validation failed',
        details: @task.errors
      )
    end
  end

  def destroy
    if @task.has_subtasks? && params[:delete_subtasks] != 'true'
      error_response(
        ApiErrorCodes::BUSINESS_RULE_VIOLATION,
        'Task has subtasks. Set delete_subtasks=true to delete all.',
        details: { subtask_count: @task.subtask_count }
      )
      return
    end

    @task.destroy!
    success_response(
      data: nil,
      message: 'Pipeline task deleted successfully'
    )
  rescue ActiveRecord::RecordNotDestroyed => e
    error_response(
      ApiErrorCodes::CANNOT_DELETE_RESOURCE,
      e.message
    )
  end

  def add_subtask
    @subtask = Task.new(legacy_attrs(@task.space).merge(parent_task: @task, space: @task.space))
    @subtask.task_type ||= @task.task_type
    @subtask.created_by = Current.user
    @subtask.actor = Current.user

    if @subtask.save
      success_response(
        data: PipelineTaskSerializer.serialize(@subtask.reload, include_parent: true),
        message: 'Subtask created successfully',
        status: :created
      )
    else
      error_response(
        ApiErrorCodes::VALIDATION_ERROR,
        'Subtask validation failed',
        details: @subtask.errors,
        status: :unprocessable_entity
      )
    end
  end

  def move
    new_parent_id = params[:new_parent_id]
    new_position = params[:new_position]&.to_i

    if @task.move_to_parent(new_parent_id, new_position)
      success_response(
        data: PipelineTaskSerializer.serialize(@task, include_parent: true, include_subtasks: true),
        message: 'Task moved successfully'
      )
    else
      error_response(
        ApiErrorCodes::VALIDATION_ERROR,
        'Failed to move task',
        details: @task.errors,
        status: :unprocessable_entity
      )
    end
  rescue StandardError => e
    error_response(
      ApiErrorCodes::INTERNAL_ERROR,
      e.message,
      status: :unprocessable_entity
    )
  end

  def reorder
    new_position = params[:position]&.to_i

    if new_position && @task.move_to_position(new_position)
      success_response(
        data: PipelineTaskSerializer.serialize(@task, include_parent: true, include_subtasks: true),
        message: 'Task reordered successfully'
      )
    else
      error_response(
        ApiErrorCodes::VALIDATION_ERROR,
        'Failed to reorder task',
        details: @task.errors.any? ? @task.errors : ['Invalid position'],
        status: :unprocessable_entity
      )
    end
  rescue StandardError => e
    error_response(
      ApiErrorCodes::INTERNAL_ERROR,
      e.message,
      status: :unprocessable_entity
    )
  end

  def complete
    descendants_to_complete = @task.descendants.count(&:open?)
    @task.complete!(Current.user)
    success_response(
      data: PipelineTaskSerializer.serialize(@task.reload, include_pipeline_item: true, include_subtasks: true)
                                  .merge(descendants_completed_count: descendants_to_complete),
      message: 'Task completed successfully'
    )
  rescue ActiveRecord::RecordInvalid => e
    error_response(ApiErrorCodes::VALIDATION_ERROR, 'Failed to complete task', details: e.record.errors,
                                                                                status: :unprocessable_entity)
  end

  def cancel
    @task.cancel!(Current.user)
    success_response(
      data: PipelineTaskSerializer.serialize(@task.reload, include_pipeline_item: true),
      message: 'Task cancelled successfully'
    )
  rescue ActiveRecord::RecordInvalid => e
    error_response(ApiErrorCodes::VALIDATION_ERROR, 'Failed to cancel task', details: e.record.errors,
                                                                              status: :unprocessable_entity)
  end

  # Reabre só a tarefa; as subtarefas ficam como estão (tasks/task-items).
  def reopen
    if @task.open?
      return error_response(ApiErrorCodes::VALIDATION_ERROR, 'Failed to reopen task',
                            details: ['Task is not closed'], status: :unprocessable_entity)
    end

    @task.reopen!(Current.user)
    success_response(
      data: PipelineTaskSerializer.serialize(@task.reload, include_pipeline_item: true, include_subtasks: true)
                                  .merge(descendants_reopened_count: 0),
      message: 'Task reopened successfully'
    )
  rescue ActiveRecord::RecordInvalid => e
    error_response(ApiErrorCodes::VALIDATION_ERROR, 'Failed to reopen task', details: e.record.errors,
                                                                              status: :unprocessable_entity)
  end

  # rubocop:disable Metrics/AbcSize
  def statistics
    open = tasks_scope.open_tasks
    @stats = {
      total: tasks_scope.count,
      pending: open.where('tasks.due_date IS NULL OR tasks.due_date >= ?', Time.current).count,
      completed: tasks_scope.done.count,
      overdue: tasks_scope.past_due.count,
      due_today: open.where(due_date: Time.current.all_day).count,
      due_this_week: open.where(due_date: Time.current.all_week).count,
      by_type: tasks_scope.group(:task_type).count,
      by_assignee: open.joins(:assignments).group('task_assignees.user_id').count,
      by_priority: open.left_joins(:priority).group('task_priorities.key').count
    }

    success_response(
      data: @stats,
      message: 'Pipeline task statistics retrieved successfully'
    )
  end
  # rubocop:enable Metrics/AbcSize

  # Creates a PipelineTask on a conversation's active pipeline_item. Consumed by
  # the evo-flow Journey "Create Pipeline Task" node. A conversation with no
  # active pipeline_item degrades to a logged skip. created_by falls back through
  # the conversation/item owners because the Journey call is service-authenticated
  # (no Current.user) and the Community fork has no SuperAdmin system user.
  def for_conversation
    conversation = find_conversation(params[:conversation_id])
    return error_response(ApiErrorCodes::CONVERSATION_NOT_FOUND, 'Conversation not found') if conversation.nil?

    pipeline_item = conversation.pipeline_items.active.first
    return skip_task('no_pipeline_item', conversation) if pipeline_item.nil?

    creator = resolve_task_creator(conversation, pipeline_item)
    return skip_task('no_creator', conversation) if creator.nil?

    task = create_conversation_task(pipeline_item, creator)
    success_response(
      data: { created: true, task_id: task.id },
      message: 'Pipeline task created successfully',
      status: :created
    )
  rescue ActiveRecord::RecordInvalid => e
    error_response(ApiErrorCodes::VALIDATION_ERROR, e.message, details: e.record.errors.as_json)
  end

  private

  def find_conversation(ref)
    Conversation.find_by(id: ref) || Conversation.find_by(display_id: ref)
  end

  def create_conversation_task(pipeline_item, creator)
    space = Tasks::Space.default_space
    attrs = Tasks::LegacyAttributes.new(space).call(
      title: params[:title], description: params[:description],
      task_type: params[:task_type].presence || 'call', priority: params[:priority].presence || 'low',
      assigned_to_id: resolve_assignee_id(params[:assigned_to_id]), due_date: calculate_due_date(params[:due_in])
    )
    pipeline_item.tasks.create!(attrs.merge(space: space, created_by: creator))
  end

  # assigned_to has no DB foreign key and the belongs_to is optional, so a stale
  # assignee id (e.g. a deleted user) would be silently stored as a dangling
  # reference. Drop it and create the task unassigned rather than fail the whole
  # automation step.
  def resolve_assignee_id(assigned_to_id)
    return nil if assigned_to_id.blank?
    return assigned_to_id if User.exists?(id: assigned_to_id)

    Rails.logger.warn(
      "PipelineTasks#for_conversation: assigned_to_id #{assigned_to_id.inspect} " \
      'is not a known user; creating task unassigned'
    )
    nil
  rescue StandardError
    nil
  end

  def skip_task(reason, conversation)
    Rails.logger.warn(
      "PipelineTasks#for_conversation: conversation #{conversation.id} skipped (#{reason})"
    )
    success_response(
      data: { created: false, skipped: true, reason: reason },
      message: 'Pipeline task skipped'
    )
  end

  def resolve_task_creator(conversation, pipeline_item)
    Current.user || conversation.assignee || pipeline_item.assigned_by ||
      User.order(:created_at).first
  end

  DUE_DATE_UNITS = %w[minutes hours days weeks months].freeze

  def calculate_due_date(due_in)
    return nil if due_in.blank?
    return Time.zone.parse(due_in) if due_in.is_a?(String) && due_in.match?(/^\d{4}-\d{2}-\d{2}/)

    value, unit = due_in.to_s.split('.')
    return nil unless value.present? && DUE_DATE_UNITS.include?(unit)

    value.to_i.public_send(unit).from_now
  rescue StandardError => e
    Rails.logger.error "Error parsing due_date: #{e.message}"
    nil
  end

  def set_pipeline_item
    @pipeline = Pipeline.find(params[:pipeline_id])
    @pipeline_item = @pipeline.pipeline_items.find(params[:pipeline_item_id])
  end

  def set_task
    @pipeline = Pipeline.find(params[:pipeline_id]) if params[:pipeline_id].present?
    @task = Task.includes(*LEGACY_INCLUDES).find_by(id: params[:id])
    raise ActiveRecord::RecordNotFound if @task.nil? || !Tasks::Access.new(Current.user).can_view_task?(@task) &&
                                          !service_authenticated?
  end

  def authorize_task
    authorize @task, policy_class: PipelineTaskPolicy
  end

  def tasks_scope
    if params[:pipeline_item_id].present?
      @pipeline_item.tasks
    else
      Tasks::Access.new(Current.user).visible_tasks(Task.for_pipeline_items)
    end
  end

  # rubocop:disable Metrics/AbcSize, Metrics/CyclomaticComplexity, Metrics/PerceivedComplexity
  def apply_filters(scope)
    scope = legacy_status_filter(scope, params[:status]) if params[:status].present?
    scope = scope.where(task_type: params[:task_type]) if params[:task_type].present?
    scope = scope.joins(:priority).where(task_priorities: { key: params[:priority] }) if params[:priority].present?
    scope = scope.where(id: Tasks::Assignee.where(user_id: params[:assigned_to_id]).select(:task_id)) if params[:assigned_to_id].present?
    scope = scope.where(created_by_id: params[:created_by_id]) if params[:created_by_id].present?

    # Date filters
    scope = scope.where('tasks.due_date >= ?', params[:due_date_from]) if params[:due_date_from].present?
    scope = scope.where('tasks.due_date <= ?', params[:due_date_to]) if params[:due_date_to].present?
    scope = scope.open_tasks.where(due_date: Time.current.all_day) if params[:due_today] == 'true'
    scope = scope.open_tasks.where(due_date: Time.current.all_week) if params[:due_this_week] == 'true'
    scope = scope.past_due if params[:past_due] == 'true'

    scope
  end

  def legacy_status_filter(scope, status)
    case status.to_s
    when 'completed' then scope.done
    when 'cancelled' then scope.where(status_category: Tasks::CATEGORIES[:cancelled])
    when 'overdue' then scope.past_due
    when 'pending' then scope.open_tasks.where('tasks.due_date IS NULL OR tasks.due_date >= ?', Time.current)
    else scope
    end
  end

  def legacy_attrs(space)
    Tasks::LegacyAttributes.new(space).call(task_params)
  end
  # rubocop:enable Metrics/AbcSize, Metrics/CyclomaticComplexity, Metrics/PerceivedComplexity

  def task_params
    params.require(:task).permit(
      :title,
      :description,
      :task_type,
      :due_date,
      :assigned_to_id,
      :priority,
      :status,
      :parent_task_id,
      :position,
      assignee_ids: [],
      metadata: {}
    )
  end

end
