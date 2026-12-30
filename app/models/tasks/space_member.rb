# frozen_string_literal: true

# == Schema Information
#
# Table name: task_space_members
#
#  id         :uuid             not null, primary key
#  role       :integer          default("member"), not null
#  created_at :datetime         not null
#  updated_at :datetime         not null
#  space_id   :uuid             not null
#  user_id    :uuid             not null
#
# Indexes
#
#  index_task_space_members_on_space_id              (space_id)
#  index_task_space_members_on_space_id_and_user_id  (space_id,user_id) UNIQUE
#  index_task_space_members_on_user_id               (user_id)
#
# Foreign Keys
#
#  fk_rails_...  (space_id => task_spaces.id) ON DELETE => cascade
#  fk_rails_...  (user_id => users.id) ON DELETE => cascade
#
class Tasks::SpaceMember < ApplicationRecord
  enum :role, { admin: 0, member: 1, guest: 2 }, prefix: :role

  belongs_to :space, class_name: 'Tasks::Space'
  belongs_to :user

  validates :user_id, uniqueness: { scope: :space_id }
end
