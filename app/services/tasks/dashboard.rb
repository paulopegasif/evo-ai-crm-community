# frozen_string_literal: true

module Tasks
  # Painel da equipe de um espaço (tasks/views "Painel da equipe").
  class Dashboard
    def initialize(space, user)
      @space = space
      @user = user
    end

    def call
      tasks = Tasks::Access.new(@user).visible_tasks(::Task.where(space_id: @space.id))
      now = Time.current
      open = tasks.open_tasks
      {
        totals: {
          open: open.count,
          overdue: open.where('tasks.due_date < ?', now).count,
          done_7d: tasks.done.where(completed_at: 7.days.ago..now).count,
          done_30d: tasks.done.where(completed_at: 30.days.ago..now).count
        },
        workload: workload(open, now),
        by_status: tasks.group(:status_id).count.map { |id, n| { status_id: id, count: n } },
        by_priority: open.group(:priority_id).count.map { |id, n| { priority_id: id, count: n } },
        projects_at_risk: projects_at_risk
      }
    end

    private

    def workload(open, now)
      rows = open.joins(:assignments).group('task_assignees.user_id').pluck(
        'task_assignees.user_id', Arel.sql('COUNT(*)'),
        Arel.sql(::Task.sanitize_sql(['COUNT(*) FILTER (WHERE tasks.due_date < ?)', now])),
        Arel.sql('COALESCE(SUM(tasks.estimate_hours), 0)')
      )
      users = User.where(id: rows.map(&:first)).index_by(&:id)
      unassigned = open.where.not(id: Tasks::Assignee.select(:task_id)).count
      list = rows.map do |uid, count, overdue, est|
        { user: Tasks::Serializer.user(users[uid]), open: count, overdue: overdue, open_estimate_hours: est.to_f }
      end
      list.sort_by { |r| [-r[:overdue], -r[:open]] } + [{ user: nil, open: unassigned, overdue: nil, open_estimate_hours: nil }]
    end

    def projects_at_risk
      projects = @space.projects.active.includes(:status, :priority, :owner, :members)
                       .where(status_category: Tasks::OPEN_CATEGORIES)
      stats = Tasks::ProjectStats.for(projects)
      projects.select { |p| %w[at_risk late].include?(stats[p.id][:health]) }
              .map { |p| Tasks::Serializer.project(p, stats: stats[p.id]) }
    end
  end
end
