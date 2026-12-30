# frozen_string_literal: true

# "Minhas tarefas" (tasks/views): abertas em que sou responsável, agrupadas por prazo;
# abas created (criadas por mim), following (seguindo) e done (concluídas nos últimos 14 dias).
class Api::V1::Tasks::MyTasksController < Api::V1::Tasks::BaseController
  LIMIT = 500

  def index
    tab = params[:tab].presence || 'assigned'
    scope = access.visible_tasks(::Task.all)
    scope = case tab
            when 'created' then scope.open_tasks.where(created_by_id: Current.user.id)
            when 'following' then scope.open_tasks.where(id: Tasks::Follower.where(user_id: Current.user.id).select(:task_id))
            when 'done' then scope.done.where(completed_at: 14.days.ago..).assigned_to_user(Current.user)
            else scope.open_tasks.assigned_to_user(Current.user)
            end
    tasks = scope.includes(*task_includes).order(Arel.sql('tasks.due_date ASC NULLS LAST'), :created_at).limit(LIMIT).to_a
    extras = Tasks::ListExtras.for(tasks)
    data = tasks.map { |t| Tasks::Serializer.task(t, extras: extras[t.id]).merge(group: group_for(t, tab)) }
    success_response(data: data, meta: { tab: tab, groups: groups_meta(data) })
  end

  private

  def group_for(task, tab)
    return 'done' if tab == 'done'
    return 'no_date' if task.due_date.nil?

    today = Time.zone.today
    date = task.due_date.in_time_zone.to_date
    return 'overdue' if task.due_date < Time.current && date < today || (date == today && task.overdue? && !task.all_day)
    return 'today' if date == today
    return 'next_7_days' if date <= today + 7

    'later'
  end

  def groups_meta(data)
    data.group_by { |t| t[:group] }.transform_values(&:size)
  end
end
