# frozen_string_literal: true

# == Schema Information
#
# Table name: task_priorities
#
#  id         :uuid             not null, primary key
#  color      :string(32)
#  key        :string(20)
#  name       :string(60)       not null
#  position   :integer          default(0), not null
#  weight     :integer          default(0), not null
#  created_at :datetime         not null
#  updated_at :datetime         not null
#  space_id   :uuid             not null
#
# Indexes
#
#  index_task_priorities_on_space_id               (space_id)
#  index_task_priorities_on_space_id_and_position  (space_id,position)
#
# Foreign Keys
#
#  fk_rails_...  (space_id => task_spaces.id) ON DELETE => cascade
#
class Tasks::Priority < ApplicationRecord
  belongs_to :space, class_name: 'Tasks::Space'

  validates :name, presence: true, length: { maximum: 60 }
  validates :name, uniqueness: { scope: :space_id, case_sensitive: false }
  validates :weight, numericality: { only_integer: true }
end
