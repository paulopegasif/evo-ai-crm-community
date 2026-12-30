# frozen_string_literal: true

class Api::V1::Tasks::PrioritiesController < Api::V1::Tasks::BaseController
  before_action :load_space
  before_action -> { require_role!(@space, :admin) }, except: :index

  def index
    success_response(data: @space.priorities.map { |p| Tasks::Serializer.priority(p) })
  end

  def create
    priority = @space.priorities.create!(priority_params.merge(position: @space.priorities.maximum(:position).to_i + 1))
    success_response(data: Tasks::Serializer.priority(priority), status: :created)
  rescue ActiveRecord::RecordInvalid => e
    unprocessable(e.record)
  end

  def update
    priority = @space.priorities.find(params[:id])
    return unprocessable(priority) unless priority.update(priority_params)

    success_response(data: Tasks::Serializer.priority(priority))
  end

  # Tarefas da prioridade removida vão para `move_to` (ou ficam sem prioridade).
  def destroy
    priority = @space.priorities.find(params[:id])
    target = params[:move_to].present? ? @space.priorities.find(params[:move_to]) : nil
    Tasks::Priority.transaction do
      ::Task.where(priority_id: priority.id).find_each do |t|
        t.actor = Current.user
        t.update!(priority: target)
        Tasks::ActivityRecorder.updated(t, Current.user, t.saved_changes)
      end
      Tasks::Project.where(priority_id: priority.id).update_all(priority_id: target&.id)
      priority.destroy!
    end
    success_response(data: { deleted: true })
  end

  def reorder
    Array(params.require(:ids)).each_with_index { |id, idx| @space.priorities.where(id: id).update_all(position: idx) }
    success_response(data: @space.priorities.reload.map { |p| Tasks::Serializer.priority(p) })
  end

  private

  def load_space
    @space = find_space!(params[:space_id])
  end

  def priority_params
    params.require(:priority).permit(:name, :color, :weight)
  end
end
