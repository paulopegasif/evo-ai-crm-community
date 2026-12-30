# frozen_string_literal: true

# == Schema Information
#
# Table name: task_spaces
#
#  id            :uuid             not null, primary key
#  archived_at   :datetime
#  color         :string(32)
#  description   :text
#  icon          :string(64)
#  is_default    :boolean          default(FALSE), not null
#  name          :string(120)      not null
#  next_number   :integer          default(1), not null
#  position      :integer          default(0), not null
#  prefix        :string(6)        not null
#  visibility    :integer          default("open"), not null
#  created_at    :datetime         not null
#  updated_at    :datetime         not null
#  created_by_id :uuid
#
# Indexes
#
#  index_task_spaces_on_is_default  (is_default) UNIQUE WHERE is_default
#  index_task_spaces_on_prefix      (prefix) UNIQUE
#
class Tasks::Space < ApplicationRecord
  DEFAULT_TASK_STATUSES = [
    ['A fazer', '#94a3b8', :todo, true],
    ['Em andamento', '#3b82f6', :in_progress, false],
    ['Em revisão', '#a855f7', :in_progress, false],
    ['Concluída', '#22c55e', :done, false],
    ['Cancelada', '#ef4444', :cancelled, false]
  ].freeze
  DEFAULT_PROJECT_STATUSES = [
    ['Planejamento', '#94a3b8', :todo, true],
    ['Em andamento', '#3b82f6', :in_progress, false],
    ['Pausado', '#eab308', :todo, false],
    ['Concluído', '#22c55e', :done, false],
    ['Cancelado', '#ef4444', :cancelled, false]
  ].freeze
  DEFAULT_PRIORITIES = [
    ['Urgente', '#ef4444', 40, 'urgent'],
    ['Alta', '#f97316', 30, 'high'],
    ['Média', '#eab308', 20, 'medium'],
    ['Baixa', '#94a3b8', 10, 'low']
  ].freeze

  enum :visibility, { open: 0, private: 1 }, prefix: :visibility

  belongs_to :created_by, class_name: 'User', optional: true
  has_many :memberships, class_name: 'Tasks::SpaceMember', dependent: :destroy
  has_many :members, through: :memberships, source: :user
  has_many :statuses, -> { order(:position) }, class_name: 'Tasks::Status', dependent: :destroy
  has_many :priorities, -> { order(:position) }, class_name: 'Tasks::Priority', dependent: :destroy
  has_many :field_definitions, -> { order(:position) }, class_name: 'Tasks::FieldDefinition', dependent: :destroy
  has_many :projects, class_name: 'Tasks::Project', dependent: :restrict_with_error
  has_many :tasks, class_name: '::Task', dependent: :restrict_with_error
  has_many :views, class_name: 'Tasks::View', dependent: :destroy
  has_many :templates, class_name: 'Tasks::Template', dependent: :destroy

  before_validation :normalize_prefix
  validates :name, presence: true, length: { maximum: 120 }
  validates :prefix, presence: true, format: { with: /\A[A-Z]{2,6}\z/ }, uniqueness: true
  validate :default_space_not_archived

  scope :active, -> { where(archived_at: nil) }
  scope :ordered, -> { order(:position, :name) }

  def self.default_space
    find_by(is_default: true) || create_default_space!
  end

  def self.create_default_space!
    transaction do
      space = create!(name: 'Comercial', icon: '💼', color: '#3b82f6', prefix: 'COM', is_default: true)
      space.seed_defaults!(
        task_statuses: [['A fazer', '#94a3b8', :todo, true], ['Em andamento', '#3b82f6', :in_progress, false],
                        ['Concluída', '#22c55e', :done, false], ['Cancelada', '#ef4444', :cancelled, false]]
      )
      space
    end
  rescue ActiveRecord::RecordNotUnique
    find_by!(is_default: true)
  end

  # Cria status, prioridades e a visão padrão de um espaço novo.
  def seed_defaults!(task_statuses: DEFAULT_TASK_STATUSES, project_statuses: DEFAULT_PROJECT_STATUSES,
                     priorities: DEFAULT_PRIORITIES)
    task_statuses.each_with_index do |(name, color, category, default), idx|
      statuses.create!(scope: :task, name: name, color: color, category: category, position: idx, is_default: default)
    end
    project_statuses.each_with_index do |(name, color, category, default), idx|
      statuses.create!(scope: :project, name: name, color: color, category: category, position: idx, is_default: default)
    end
    priorities.each_with_index do |(name, color, weight, key), idx|
      self.priorities.create!(name: name, color: color, weight: weight, key: key, position: idx)
    end
    views.create!(name: 'Todas as tarefas', view_type: :board, shared: true, is_default: true,
                  config: { 'group_by' => 'status' })
  end

  def task_statuses
    statuses.select(&:scope_task?)
  end

  def default_status(scope = :task)
    statuses.find_by(scope: scope, is_default: true) || statuses.where(scope: scope).first
  end

  def default_status_for_category(category, scope = :task)
    statuses.where(scope: scope, category: Tasks::CATEGORIES.fetch(category.to_sym)).order(:position).first
  end

  # Número sequencial atômico (D5).
  def allocate_number!
    self.class.connection.select_value(
      self.class.sanitize_sql(['UPDATE task_spaces SET next_number = next_number + 1 WHERE id = ? RETURNING next_number - 1', id])
    ).to_i
  end

  def archived?
    archived_at.present?
  end

  private

  def normalize_prefix
    self.prefix = prefix.to_s.strip.upcase.presence
  end

  def default_space_not_archived
    errors.add(:archived_at, :default_space) if is_default? && archived_at.present?
  end
end
