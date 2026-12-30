# frozen_string_literal: true

# == Schema Information
#
# Table name: task_followers
#
#  id         :uuid             not null, primary key
#  created_at :datetime         not null
#  updated_at :datetime         not null
#  task_id    :uuid             not null
#  user_id    :uuid             not null
#
# Indexes
#
#  index_task_followers_on_task_id_and_user_id  (task_id,user_id) UNIQUE
#  index_task_followers_on_user_id              (user_id)
#
# Foreign Keys
#
#  fk_rails_...  (task_id => tasks.id) ON DELETE => cascade
#  fk_rails_...  (user_id => users.id) ON DELETE => cascade
#
class Tasks::Follower < ApplicationRecord
  belongs_to :task, class_name: '::Task'
  belongs_to :user
  validates :user_id, uniqueness: { scope: :task_id }
end
