# frozen_string_literal: true

module Tasks
  # Contadores das listas de tarefas em consultas agrupadas (D10): subtarefas, bloqueio,
  # comentários e anexos. Devolve { task_id => { ... } }.
  module ListExtras
    module_function

    def for(tasks)
      ids = tasks.map(&:id)
      return {} if ids.empty?

      subs = ::Task.where(parent_task_id: ids).where.not(status_category: Tasks::CATEGORIES[:cancelled])
                   .group(:parent_task_id).pluck(:parent_task_id, Arel.sql('COUNT(*)'),
                                                 Arel.sql('COUNT(*) FILTER (WHERE status_category = 1)'))
                   .to_h { |id, total, done| [id, [total, done]] }
      deps = Tasks::Dependency.joins('JOIN tasks b ON b.id = task_dependencies.blocker_id')
                              .where(blocked_id: ids).pluck(:blocked_id, :blocker_id, 'b.status_category')
      blocked = deps.select { |_, _, cat| Tasks::OPEN_CATEGORIES.include?(cat) }.map(&:first).to_set
      blocker_ids = deps.group_by(&:first).transform_values { |rows| rows.map(&:second) }
      comments = Tasks::Comment.where(task_id: ids, deleted_at: nil).group(:task_id).count
      files = ActiveStorage::Attachment.where(record_type: 'Task', record_id: ids, name: 'files').group(:record_id).count

      ids.index_with do |id|
        total, done = subs.fetch(id, [0, 0])
        { subtasks: { total: total, done: done }, blocked: blocked.include?(id), blocker_ids: blocker_ids.fetch(id, []),
          comments_count: comments.fetch(id, 0), attachments_count: files.fetch(id, 0) }
      end
    end
  end
end
