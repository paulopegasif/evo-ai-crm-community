# frozen_string_literal: true

# == Schema Information
#
# Table name: task_statuses
#
#  id         :uuid             not null, primary key
#  category   :integer          default("todo"), not null
#  color      :string(32)
#  is_default :boolean          default(FALSE), not null
#  name       :string(60)       not null
#  position   :integer          default(0), not null
#  scope      :integer          default("task"), not null
#  created_at :datetime         not null
#  updated_at :datetime         not null
#  space_id   :uuid             not null
#
# Indexes
#
#  index_task_statuses_on_space_id                         (space_id)
#  index_task_statuses_on_space_id_and_scope_and_position  (space_id,scope,position)
#  index_task_statuses_one_default                         (space_id,scope) UNIQUE WHERE is_default
#
# Foreign Keys
#
#  fk_rails_...  (space_id => task_spaces.id) ON DELETE => cascade
#
class Tasks::Status < ApplicationRecord
  enum :scope, { task: 0, project: 1 }, prefix: :scope
  enum :category, Tasks::CATEGORIES, prefix: :category

  belongs_to :space, class_name: 'Tasks::Space'

  validates :name, presence: true, length: { maximum: 60 }
  validates :name, uniqueness: { scope: %i[space_id scope], case_sensitive: false }

  after_update :propagate_category, if: :saved_change_to_category?

  def open?
    Tasks::OPEN_CATEGORIES.include?(self.class.categories[category])
  end

  private

  # D2: grupo denormalizado nas tarefas/projetos.
  def propagate_category
    value = self.class.categories[category]
    if scope_task?
      ::Task.where(status_id: id).update_all(status_category: value, updated_at: Time.current)
    else
      Tasks::Project.where(status_id: id).update_all(status_category: value, updated_at: Time.current)
    end
  end
end
