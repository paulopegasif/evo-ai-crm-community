# frozen_string_literal: true

# Base da API de gestão de tarefas (api/v1/tasks/*, montada só com TASKS_ENABLED).
# Acesso pelo papel no espaço (Tasks::Access, D8): o que o usuário não pode ver responde 404;
# o que ele vê mas não pode alterar responde 403.
class Api::V1::Tasks::BaseController < Api::V1::BaseController
  rescue_from Tasks::TaskWriter::Error, with: :render_writer_error
  rescue_from Tasks::Query::InvalidFilter, with: :render_invalid_filter
  rescue_from ActiveRecord::StaleObjectError, with: :render_conflict
  # 403 (não 401): o frontend trata 401 como sessão expirada e desloga.
  rescue_from Pundit::NotAuthorizedError, with: :render_forbidden

  private

  def access
    @access ||= Tasks::Access.new(Current.user)
  end

  def find_space!(id)
    space = Tasks::Space.includes(:statuses, :priorities, :field_definitions).find_by(id: id)
    not_found!('space') unless space && access.can_view_space?(space)
    space
  end

  def require_role!(space, role)
    raise Pundit::NotAuthorizedError, query: "#{role}?", record: space unless access.at_least?(space, role)
  end

  def find_task!(id)
    task = ::Task.find_by(id: id)
    not_found!('task') unless task && access.can_view_task?(task)
    task
  end

  def require_task_edit!(task)
    raise Pundit::NotAuthorizedError, query: 'update?', record: task unless access.can_edit_task?(task)
  end

  def not_found!(what)
    raise ActiveRecord::RecordNotFound.new("#{what} not found", what.classify)
  end

  def unprocessable(record_or_message, details: nil)
    if record_or_message.respond_to?(:errors)
      error_response(ApiErrorCodes::VALIDATION_ERROR, record_or_message.errors.full_messages.to_sentence,
                     details: record_or_message.errors, status: :unprocessable_entity)
    else
      error_response(ApiErrorCodes::VALIDATION_ERROR, record_or_message, details: details, status: :unprocessable_entity)
    end
  end

  def render_writer_error(error)
    code = error.status == :conflict ? ApiErrorCodes::CONFLICT : ApiErrorCodes::VALIDATION_ERROR
    code = ApiErrorCodes::RESOURCE_NOT_FOUND if error.status == :not_found
    error_response(code, error.message, details: error.details, status: error.status)
  end

  def render_invalid_filter(error)
    error_response(ApiErrorCodes::INVALID_PARAMETER, error.message, status: :bad_request)
  end

  # O around_action handle_with_exception (RequestExceptionHandler) resgata Pundit antes do
  # rescue_from e responde 401; aqui é sempre permissão negada → 403.
  def render_unauthorized(_message)
    render_forbidden(nil)
  end

  def render_forbidden(_error)
    error_response(ApiErrorCodes::FORBIDDEN, 'sem permissão para esta ação', status: :forbidden)
  end

  def render_conflict(_error)
    error_response(ApiErrorCodes::CONFLICT, 'o registro foi alterado por outra pessoa; recarregue', status: :conflict)
  end

  def task_includes
    [:status, :priority, :assignees, :requester, :created_by, :space]
  end

  def render_tasks(tasks, total: nil, page: nil, per_page: nil)
    extras = Tasks::ListExtras.for(tasks)
    success_response(
      data: tasks.map { |t| Tasks::Serializer.task(t, extras: extras[t.id]) },
      meta: { total: total, page: page, per_page: per_page }.compact
    )
  end

  def render_task(task, status: :ok)
    task = ::Task.includes(*task_includes, :project, :parent_task, :followers, :pipeline_item,
                           links: :linkable, files_attachments: :blob).find(task.id)
    extras = Tasks::ListExtras.for([task])[task.id]
    success_response(data: Tasks::Serializer.task(task, extras: extras, full: true), status: status)
  end

  # Aceita hash ou JSON em string (envio multipart com anexos).
  def permitted_json(key)
    value = params[key]
    return nil if value.nil?
    return value.to_unsafe_h if value.respond_to?(:to_unsafe_h)
    return JSON.parse(value) if value.is_a?(String) && value.strip.start_with?('{', '[')

    value
  rescue JSON::ParserError
    nil
  end
end
