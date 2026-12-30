# frozen_string_literal: true

# == Schema Information
#
# Table name: task_assignees
#
#  id         :uuid             not null, primary key
#  created_at :datetime         not null
#  updated_at :datetime         not null
#  task_id    :uuid             not null
#  user_id    :uuid             not null
#
# Indexes
#
#  index_task_assignees_on_task_id_and_user_id  (task_id,user_id) UNIQUE
#  index_task_assignees_on_user_id              (user_id)
#
# Foreign Keys
#
#  fk_rails_...  (task_id => tasks.id) ON DELETE => cascade
#  fk_rails_...  (user_id => users.id) ON DELETE => cascade
#
class Tasks::Assignee < ApplicationRecord
  belongs_to :task, class_name: '::Task'
  belongs_to :user
  validates :user_id, uniqueness: { scope: :task_id }

  after_create_commit :follow_and_notify

  private

  # Responsável vira seguidor e é notificado (sem notificar quem atribuiu a si mesmo).
  def follow_and_notify
    task.follow!(user)
    Tasks::Notifier.assigned(task, user, Current.user)
  end
end
