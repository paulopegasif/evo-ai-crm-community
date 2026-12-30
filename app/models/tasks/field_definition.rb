# frozen_string_literal: true

# == Schema Information
#
# Table name: task_field_definitions
#
#  id         :uuid             not null, primary key
#  field_type :integer          not null
#  name       :string(80)       not null
#  options    :jsonb            not null
#  position   :integer          default(0), not null
#  target     :integer          default("task"), not null
#  created_at :datetime         not null
#  updated_at :datetime         not null
#  space_id   :uuid             not null
#
# Indexes
#
#  idx_on_space_id_target_position_140d4dadea  (space_id,target,position)
#  index_task_field_definitions_on_space_id    (space_id)
#
# Foreign Keys
#
#  fk_rails_...  (space_id => task_spaces.id) ON DELETE => cascade
#
class Tasks::FieldDefinition < ApplicationRecord
  MAX_PER_TARGET = 50

  enum :target, { task: 0, project: 1 }, prefix: :target
  enum :field_type, { text: 0, number: 1, date: 2, select: 3, multi_select: 4, person: 5, url: 6, checkbox: 7 },
       prefix: :type

  belongs_to :space, class_name: 'Tasks::Space'

  before_validation :normalize_options
  validates :name, presence: true, length: { maximum: 80 }
  validates :name, uniqueness: { scope: %i[space_id target], case_sensitive: false }
  validate :options_shape
  validate :limit_per_target, on: :create

  def option_ids
    Array(options).map { |o| o['id'] }
  end

  def choice?
    type_select? || type_multi_select?
  end

  private

  def normalize_options
    self.options = Array(options).filter_map do |o|
      o = o.to_h.stringify_keys
      next if o['name'].blank?

      { 'id' => o['id'].presence || SecureRandom.hex(4), 'name' => o['name'].to_s.strip[0, 80], 'color' => o['color'].presence }
    end
  end

  def options_shape
    return unless choice?

    errors.add(:options, :blank) if options.empty?
    names = options.map { |o| o['name'].downcase }
    errors.add(:options, :taken) if names.uniq.size != names.size
  end

  def limit_per_target
    return if space.blank?
    return if space.field_definitions.where(target: target).count < MAX_PER_TARGET

    errors.add(:base, "limite de #{MAX_PER_TARGET} campos atingido")
  end
end
