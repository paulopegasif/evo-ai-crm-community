# frozen_string_literal: true

# == Schema Information
#
# Table name: task_templates
#
#  id            :uuid             not null, primary key
#  description   :text
#  is_default    :boolean          default(FALSE), not null
#  kind          :integer          default("task"), not null
#  name          :string(120)      not null
#  payload       :jsonb            not null
#  created_at    :datetime         not null
#  updated_at    :datetime         not null
#  created_by_id :uuid
#  space_id      :uuid             not null
#
# Indexes
#
#  index_task_templates_on_space_id           (space_id)
#  index_task_templates_on_space_id_and_kind  (space_id,kind)
#
# Foreign Keys
#
#  fk_rails_...  (space_id => task_spaces.id) ON DELETE => cascade
#
class Tasks::Template < ApplicationRecord
  enum :kind, { task: 0, project: 1 }, prefix: :kind

  belongs_to :space, class_name: 'Tasks::Space'
  belongs_to :created_by, class_name: 'User', optional: true

  validates :name, presence: true, length: { maximum: 120 }
  validate :payload_is_hash

  before_save :unset_other_defaults, if: -> { is_default? && will_save_change_to_is_default? }

  private

  def payload_is_hash
    errors.add(:payload, :invalid) unless payload.is_a?(Hash)
  end

  def unset_other_defaults
    self.class.where(space_id: space_id, kind: kind, is_default: true).where.not(id: id).update_all(is_default: false)
  end
end
