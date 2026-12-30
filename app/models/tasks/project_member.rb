# frozen_string_literal: true

# == Schema Information
#
# Table name: task_project_members
#
#  id         :uuid             not null, primary key
#  created_at :datetime         not null
#  updated_at :datetime         not null
#  project_id :uuid             not null
#  user_id    :uuid             not null
#
# Indexes
#
#  index_task_project_members_on_project_id              (project_id)
#  index_task_project_members_on_project_id_and_user_id  (project_id,user_id) UNIQUE
#  index_task_project_members_on_user_id                 (user_id)
#
# Foreign Keys
#
#  fk_rails_...  (project_id => task_projects.id) ON DELETE => cascade
#  fk_rails_...  (user_id => users.id) ON DELETE => cascade
#
class Tasks::ProjectMember < ApplicationRecord
  belongs_to :project, class_name: 'Tasks::Project'
  belongs_to :user
  validates :user_id, uniqueness: { scope: :project_id }
end
