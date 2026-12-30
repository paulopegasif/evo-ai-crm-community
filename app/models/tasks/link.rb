# frozen_string_literal: true

# == Schema Information
#
# Table name: task_links
#
#  id            :uuid             not null, primary key
#  linkable_type :string           not null
#  created_at    :datetime         not null
#  updated_at    :datetime         not null
#  created_by_id :uuid
#  linkable_id   :uuid             not null
#  task_id       :uuid             not null
#
# Indexes
#
#  index_task_links_on_linkable_type_and_linkable_id  (linkable_type,linkable_id)
#  index_task_links_on_task_id                        (task_id)
#  index_task_links_unique                            (task_id,linkable_type,linkable_id) UNIQUE
#
# Foreign Keys
#
#  fk_rails_...  (task_id => tasks.id) ON DELETE => cascade
#
class Tasks::Link < ApplicationRecord
  belongs_to :task, class_name: '::Task'
  belongs_to :linkable, polymorphic: true
  belongs_to :created_by, class_name: 'User', optional: true

  validates :linkable_id, uniqueness: { scope: %i[task_id linkable_type] }
  validate :allowed_type

  private

  def allowed_type
    errors.add(:linkable_type, :inclusion) unless Tasks::LinkRegistry.allowed?(linkable_type)
  end
end
