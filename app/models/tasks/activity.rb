# frozen_string_literal: true

# == Schema Information
#
# Table name: task_activities
#
#  id           :uuid             not null, primary key
#  action       :string(40)       not null
#  changes_data :jsonb            not null
#  created_at   :datetime         not null
#  actor_id     :uuid
#  task_id      :uuid             not null
#
# Indexes
#
#  index_task_activities_on_task_id_and_created_at  (task_id,created_at)
#
# Foreign Keys
#
#  fk_rails_...  (task_id => tasks.id) ON DELETE => cascade
#
# Histórico da tarefa (D7). Somente inserção.
class Tasks::Activity < ApplicationRecord
  belongs_to :task, class_name: '::Task'
  belongs_to :actor, class_name: 'User', optional: true

  validates :action, presence: true

  def readonly?
    persisted?
  end
end
