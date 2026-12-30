# frozen_string_literal: true

# == Schema Information
#
# Table name: task_projects
#
#  id              :uuid             not null, primary key
#  archived_at     :datetime
#  body            :jsonb
#  body_text       :text
#  custom_fields   :jsonb            not null
#  due_date        :date
#  icon            :string(64)
#  lock_version    :integer          default(0), not null
#  name            :string(255)      not null
#  position        :integer          default(0), not null
#  start_date      :date
#  status_category :integer          default(0), not null
#  created_at      :datetime         not null
#  updated_at      :datetime         not null
#  created_by_id   :uuid
#  owner_id        :uuid
#  priority_id     :uuid
#  space_id        :uuid             not null
#  status_id       :uuid             not null
#
# Indexes
#
#  index_task_projects_on_custom_fields  (custom_fields) USING gin
#  index_task_projects_on_owner_id       (owner_id)
#  index_task_projects_on_priority_id    (priority_id)
#  index_task_projects_on_space_id       (space_id)
#  index_task_projects_on_status_id      (status_id)
#
# Foreign Keys
#
#  fk_rails_...  (owner_id => users.id) ON DELETE => nullify
#  fk_rails_...  (priority_id => task_priorities.id) ON DELETE => nullify
#  fk_rails_...  (space_id => task_spaces.id)
#  fk_rails_...  (status_id => task_statuses.id)
#
class Tasks::Project < ApplicationRecord
  include Tasks::HasRichBody

  belongs_to :space, class_name: 'Tasks::Space'
  belongs_to :status, class_name: 'Tasks::Status'
  belongs_to :priority, class_name: 'Tasks::Priority', optional: true
  belongs_to :owner, class_name: 'User', optional: true
  belongs_to :created_by, class_name: 'User', optional: true
  has_many :memberships, class_name: 'Tasks::ProjectMember', dependent: :destroy
  has_many :members, through: :memberships, source: :user
  has_many :tasks, class_name: '::Task', dependent: :restrict_with_error

  before_validation :apply_default_status, on: :create
  before_validation :sync_status_category

  validates :name, presence: true, length: { maximum: 255 }
  validate :status_belongs_to_space
  validate :priority_belongs_to_space
  validate :dates_in_order

  scope :active, -> { where(archived_at: nil) }

  def archived?
    archived_at.present?
  end

  private

  def apply_default_status
    self.status ||= space&.default_status(:project)
  end

  def sync_status_category
    self.status_category = Tasks::Status.categories[status.category] if status
  end

  def status_belongs_to_space
    errors.add(:status, :invalid) if status && (status.space_id != space_id || !status.scope_project?)
  end

  def priority_belongs_to_space
    errors.add(:priority, :invalid) if priority && priority.space_id != space_id
  end

  def dates_in_order
    return unless start_date && due_date && due_date < start_date

    errors.add(:due_date, :before_start)
  end
end
