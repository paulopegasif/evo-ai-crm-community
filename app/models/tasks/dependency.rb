# frozen_string_literal: true

# == Schema Information
#
# Table name: task_dependencies
#
#  id            :uuid             not null, primary key
#  created_at    :datetime         not null
#  updated_at    :datetime         not null
#  blocked_id    :uuid             not null
#  blocker_id    :uuid             not null
#  created_by_id :uuid
#
# Indexes
#
#  index_task_dependencies_on_blocked_id                 (blocked_id)
#  index_task_dependencies_on_blocker_id                 (blocker_id)
#  index_task_dependencies_on_blocker_id_and_blocked_id  (blocker_id,blocked_id) UNIQUE
#
# Foreign Keys
#
#  fk_rails_...  (blocked_id => tasks.id) ON DELETE => cascade
#  fk_rails_...  (blocker_id => tasks.id) ON DELETE => cascade
#
class Tasks::Dependency < ApplicationRecord
  belongs_to :blocker, class_name: '::Task'
  belongs_to :blocked, class_name: '::Task'

  validates :blocked_id, uniqueness: { scope: :blocker_id }
  validate :not_self
  validate :no_cycle

  private

  def not_self
    errors.add(:blocker, :self_reference) if blocker_id.present? && blocker_id == blocked_id
  end

  # Ciclo: o "bloqueado" já bloqueia (direta ou indiretamente) o "bloqueador".
  def no_cycle
    return if blocker_id.blank? || blocked_id.blank? || blocker_id == blocked_id

    sql = <<~SQL.squish
      WITH RECURSIVE chain(id) AS (
        SELECT blocked_id FROM task_dependencies WHERE blocker_id = :start
        UNION
        SELECT d.blocked_id FROM task_dependencies d JOIN chain c ON d.blocker_id = c.id
      ) SELECT 1 FROM chain WHERE id = :target LIMIT 1
    SQL
    hit = self.class.connection.select_value(self.class.sanitize_sql([sql, { start: blocked_id, target: blocker_id }]))
    errors.add(:base, :dependency_cycle, message: 'criaria um ciclo de dependências') if hit
  end
end
