# frozen_string_literal: true

# == Schema Information
#
# Table name: task_views
#
#  id         :uuid             not null, primary key
#  config     :jsonb            not null
#  is_default :boolean          default(FALSE), not null
#  name       :string(80)       not null
#  position   :integer          default(0), not null
#  shared     :boolean          default(FALSE), not null
#  view_type  :integer          default("table"), not null
#  created_at :datetime         not null
#  updated_at :datetime         not null
#  owner_id   :uuid
#  project_id :uuid
#  space_id   :uuid
#
# Indexes
#
#  index_task_views_on_owner_id    (owner_id)
#  index_task_views_on_project_id  (project_id)
#  index_task_views_on_space_id    (space_id)
#
# Foreign Keys
#
#  fk_rails_...  (owner_id => users.id) ON DELETE => cascade
#  fk_rails_...  (project_id => task_projects.id) ON DELETE => cascade
#  fk_rails_...  (space_id => task_spaces.id) ON DELETE => cascade
#
class Tasks::View < ApplicationRecord
  enum :view_type, { table: 0, board: 1, calendar: 2, timeline: 3 }, prefix: :type

  belongs_to :space, class_name: 'Tasks::Space', optional: true
  belongs_to :project, class_name: 'Tasks::Project', optional: true
  belongs_to :owner, class_name: 'User', optional: true

  validates :name, presence: true, length: { maximum: 80 }
  validate :has_scope

  private

  def has_scope
    errors.add(:space, :blank) if space_id.blank? && project_id.blank? && owner_id.blank?
  end
end
