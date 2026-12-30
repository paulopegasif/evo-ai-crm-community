# frozen_string_literal: true

module Tasks
  # Indicadores calculados dos projetos (tasks/projects): uma consulta agrupada por página.
  module ProjectStats
    RISK_DAYS = 7
    RISK_PROGRESS = 70

    module_function

    def for(projects)
      ids = projects.map(&:id)
      return {} if ids.empty?

      now = ::Task.connection.quote(Time.current)
      rows = ::Task.where(project_id: ids).group(:project_id).pluck(
        :project_id,
        Arel.sql('COUNT(*)'),
        Arel.sql('COUNT(*) FILTER (WHERE status_category = 1)'),
        Arel.sql('COUNT(*) FILTER (WHERE status_category = 2)'),
        Arel.sql("COUNT(*) FILTER (WHERE status_category IN (0, 4) AND due_date < #{now})"),
        Arel.sql('COALESCE(SUM(estimate_hours) FILTER (WHERE status_category IN (0, 4)), 0)')
      ).to_h { |id, *vals| [id, vals] }

      projects.to_h { |p| [p.id, compute(p, rows.fetch(p.id, [0, 0, 0, 0, 0]))] }
    end

    def compute(project, (total, done, cancelled, overdue, open_estimate))
      counted = total - cancelled
      progress = counted.positive? ? ((done.to_f / counted) * 100).round : 0
      days = project.due_date ? (project.due_date - Date.current).to_i : nil
      { total: total, done: done, cancelled: cancelled, open: total - done - cancelled, overdue: overdue,
        progress: progress, days_until_due: days, open_estimate_hours: open_estimate.to_f,
        health: health(project, progress, overdue, days) }
    end

    def health(project, progress, overdue, days)
      return 'done' if project.status_category.to_i == Tasks::CATEGORIES[:done]
      return 'cancelled' if project.status_category.to_i == Tasks::CATEGORIES[:cancelled]
      return 'late' if days&.negative?
      return 'at_risk' if overdue.positive? || (days && days <= RISK_DAYS && progress < RISK_PROGRESS)

      'on_track'
    end
  end
end
