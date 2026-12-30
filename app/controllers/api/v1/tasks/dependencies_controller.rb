# frozen_string_literal: true

# Dependências: POST { blocker_id } marca a tarefa como bloqueada por outra.
class Api::V1::Tasks::DependenciesController < Api::V1::Tasks::BaseController
  def create
    task = find_task!(params[:item_id])
    require_task_edit!(task)
    blocker = find_task!(params.require(:blocker_id))
    dep = Tasks::Dependency.new(blocker: blocker, blocked: task, created_by_id: Current.user.id)
    return unprocessable(dep) unless dep.save

    Tasks::ActivityRecorder.record(task, Current.user, 'dependency_added', { 'blocker' => Tasks::Serializer.task_ref(blocker) })
    render_task(task, status: :created)
  end

  # :id = id da tarefa bloqueadora (ou da dependência).
  def destroy
    task = find_task!(params[:item_id])
    require_task_edit!(task)
    dep = Tasks::Dependency.where(blocked_id: task.id).where(blocker_id: params[:id]).or(
      Tasks::Dependency.where(blocked_id: task.id, id: params[:id])
    ).first!
    dep.destroy!
    Tasks::ActivityRecorder.record(task, Current.user, 'dependency_removed', { 'blocker_id' => dep.blocker_id })
    render_task(task)
  end
end
