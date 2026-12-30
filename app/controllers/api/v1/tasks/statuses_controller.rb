# frozen_string_literal: true

# Status de tarefa e de projeto do espaço (tasks/spaces "Status configuráveis com grupos").
class Api::V1::Tasks::StatusesController < Api::V1::Tasks::BaseController
  before_action :load_space
  before_action -> { require_role!(@space, :admin) }, except: :index

  def index
    success_response(data: @space.statuses.map { |s| Tasks::Serializer.status(s) })
  end

  def create
    scope = params.dig(:status, :scope).presence || 'task'
    status = @space.statuses.new(status_params.merge(scope: scope,
                                                     position: @space.statuses.where(scope: scope).maximum(:position).to_i + 1))
    Tasks::Status.transaction do
      @space.statuses.where(scope: scope).update_all(is_default: false) if status.is_default?
      status.save!
    end
    success_response(data: Tasks::Serializer.status(status), status: :created)
  rescue ActiveRecord::RecordInvalid => e
    unprocessable(e.record)
  rescue ArgumentError => e
    unprocessable(e.message)
  end

  def update
    status = @space.statuses.find(params[:id])
    Tasks::Status.transaction do
      if ActiveModel::Type::Boolean.new.cast(status_params[:is_default]) == true
        @space.statuses.where(scope: status.scope).where.not(id: status.id).update_all(is_default: false)
      elsif status_params.key?(:is_default) && status.is_default?
        raise ArgumentError, 'a lista precisa de um status padrão'
      end
      status.update!(status_params)
      ensure_groups!(status.scope)
    end
    success_response(data: Tasks::Serializer.status(status))
  rescue ActiveRecord::RecordInvalid => e
    unprocessable(e.record)
  rescue ArgumentError => e
    unprocessable(e.message)
  end

  # Excluir status em uso exige o destino (`move_to`), que recebe as tarefas/projetos dele.
  def destroy
    status = @space.statuses.find(params[:id])
    model = status.scope_task? ? ::Task : Tasks::Project
    in_use = model.where(status_id: status.id).count
    target = @space.statuses.find_by(id: params[:move_to], scope: status.scope) if params[:move_to].present?
    if in_use.positive? && target.nil?
      return unprocessable('escolha o status de destino', details: { in_use: in_use, requires_target: true })
    end

    Tasks::Status.transaction do
      if target
        model.where(status_id: status.id).find_each do |record|
          record.actor = Current.user if record.respond_to?(:actor=)
          record.update!(status: target)
        end
      end
      was_default = status.is_default?
      status.destroy!
      make_default!(target || @space.statuses.where(scope: status.scope).first) if was_default
      ensure_groups!(status.scope)
    end
    success_response(data: { deleted: true, moved: in_use })
  rescue ArgumentError => e
    unprocessable(e.message)
  end

  def reorder
    ids = Array(params.require(:ids))
    Tasks::Status.transaction do
      ids.each_with_index { |id, idx| @space.statuses.where(id: id).update_all(position: idx) }
    end
    success_response(data: @space.statuses.reload.map { |s| Tasks::Serializer.status(s) })
  end

  private

  def load_space
    @space = find_space!(params[:space_id])
  end

  def status_params
    params.require(:status).permit(:name, :color, :category, :is_default)
  end

  def make_default!(status)
    return if status.nil?

    @space.statuses.where(scope: status.scope).where.not(id: status.id).update_all(is_default: false)
    status.update_columns(is_default: true) unless status.is_default?
  end

  # Ao menos um status em a_fazer e em concluido (tasks/spaces).
  def ensure_groups!(scope)
    cats = @space.statuses.where(scope: scope).pluck(:category)
    return if cats.include?('todo') && cats.include?('done')

    raise ArgumentError, 'é preciso ao menos um status "a fazer" e um "concluído"'
  end
end
