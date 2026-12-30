# frozen_string_literal: true

# == Schema Information
#
# Table name: tasks
#
#  id                   :uuid             not null, primary key
#  all_day              :boolean          default(FALSE), not null
#  body                 :jsonb
#  body_text            :text
#  completed_at         :datetime
#  custom_fields        :jsonb            not null
#  depth                :integer          default(0), not null
#  due_date             :datetime
#  estimate_hours       :decimal(8, 2)
#  lock_version         :integer          default(0), not null
#  metadata             :jsonb
#  number               :integer          not null
#  position             :integer          default(0), not null
#  recurrence           :jsonb
#  start_date           :datetime
#  status_category      :integer          default("todo"), not null
#  task_type            :integer
#  title                :string(255)      not null
#  created_at           :datetime         not null
#  updated_at           :datetime         not null
#  created_by_id        :uuid             not null
#  parent_task_id       :uuid
#  pipeline_item_id     :uuid
#  priority_id          :uuid
#  project_id           :uuid
#  recurrence_source_id :uuid
#  requester_id         :uuid
#  space_id             :uuid             not null
#  status_id            :uuid             not null
#  template_id          :uuid
#
# Indexes
#
#  index_tasks_on_body_text_trgm                        (body_text) USING gin
#  index_tasks_on_created_by_id                         (created_by_id)
#  index_tasks_on_custom_fields                         (custom_fields) USING gin
#  index_tasks_on_due_date                              (due_date)
#  index_tasks_on_parent_task_id                        (parent_task_id)
#  index_tasks_on_parent_task_id_and_position           (parent_task_id,position)
#  index_tasks_on_pipeline_item_id                      (pipeline_item_id)
#  index_tasks_on_pipeline_item_id_and_parent_task_id   (pipeline_item_id,parent_task_id)
#  index_tasks_on_pipeline_item_id_and_status_category  (pipeline_item_id,status_category)
#  index_tasks_on_project_id                            (project_id)
#  index_tasks_on_recurrence_source_id                  (recurrence_source_id) UNIQUE
#  index_tasks_on_space_id_and_number                   (space_id,number) UNIQUE
#  index_tasks_on_space_id_and_status_category          (space_id,status_category)
#  index_tasks_on_status_id                             (status_id)
#  index_tasks_on_title_trgm                            (title) USING gin
#  index_tasks_open_by_due_date                         (status_category,due_date) WHERE (status_category = ANY (ARRAY[0, 4]))
#
# Foreign Keys
#
#  fk_rails_...  (parent_task_id => tasks.id)
#  fk_rails_...  (pipeline_item_id => pipeline_items.id)
#  fk_rails_...  (priority_id => task_priorities.id) ON DELETE => nullify
#  fk_rails_...  (project_id => task_projects.id) ON DELETE => nullify
#  fk_rails_...  (recurrence_source_id => tasks.id) ON DELETE => nullify
#  fk_rails_...  (requester_id => users.id) ON DELETE => nullify
#  fk_rails_...  (space_id => task_spaces.id)
#  fk_rails_...  (status_id => task_statuses.id)
#
class Task < ApplicationRecord
  include Tasks::HasRichBody

  MAX_DEPTH = 4 # 0 = raiz … 4 = quinto nível
  MAX_ATTACHMENT_SIZE = 40.megabytes

  # Ator da alteração corrente (histórico e notificações); preenchido por controllers/serviços.
  attr_accessor :actor

  belongs_to :space, class_name: 'Tasks::Space'
  belongs_to :project, class_name: 'Tasks::Project', optional: true
  belongs_to :status, class_name: 'Tasks::Status'
  belongs_to :priority, class_name: 'Tasks::Priority', optional: true
  belongs_to :pipeline_item, optional: true
  belongs_to :created_by, class_name: 'User'
  belongs_to :requester, class_name: 'User', optional: true
  belongs_to :parent_task, class_name: 'Task', optional: true
  belongs_to :recurrence_source, class_name: 'Task', optional: true
  belongs_to :template, class_name: 'Tasks::Template', optional: true

  has_many :subtasks, -> { order(:position) }, class_name: 'Task', foreign_key: :parent_task_id,
                                               dependent: :destroy, inverse_of: :parent_task
  has_many :assignments, class_name: 'Tasks::Assignee', dependent: :delete_all
  has_many :assignees, through: :assignments, source: :user
  has_many :followings, class_name: 'Tasks::Follower', dependent: :delete_all
  has_many :followers, through: :followings, source: :user
  has_many :blocker_links, class_name: 'Tasks::Dependency', foreign_key: :blocked_id, dependent: :delete_all
  has_many :blockers, through: :blocker_links, source: :blocker
  has_many :blocking_links, class_name: 'Tasks::Dependency', foreign_key: :blocker_id, dependent: :delete_all
  has_many :blocking, through: :blocking_links, source: :blocked
  has_many :links, class_name: 'Tasks::Link', dependent: :delete_all
  has_many :comments, class_name: 'Tasks::Comment', dependent: :destroy
  has_many :activities, -> { order(:created_at) }, class_name: 'Tasks::Activity', dependent: :delete_all
  has_many_attached :files

  has_one :pipeline, through: :pipeline_item
  has_one :conversation, through: :pipeline_item
  has_one :contact, through: :pipeline_item

  enum :task_type, { call: 0, email: 1, meeting: 2, follow_up: 3, note: 4, other: 5 }, prefix: true
  enum :status_category, Tasks::CATEGORIES, prefix: :category

  validates :title, presence: true, length: { maximum: 255 }
  validates :estimate_hours, numericality: { greater_than_or_equal_to: 0, less_than: 100_000 }, allow_nil: true
  validate :status_belongs_to_space
  validate :project_belongs_to_space
  validate :priority_belongs_to_space
  validate :parent_task_consistency
  validate :prevent_circular_hierarchy
  validate :max_hierarchy_depth
  validate :dates_in_order
  validate :attachment_sizes
  validate :custom_fields_valid

  scope :open_tasks, -> { where(status_category: Tasks::OPEN_CATEGORIES) }
  scope :closed_tasks, -> { where(status_category: Tasks::CLOSED_CATEGORIES) }
  scope :done, -> { where(status_category: Tasks::CATEGORIES[:done]) }
  scope :past_due, -> { open_tasks.where('tasks.due_date < ?', Time.current) }
  scope :due_soon, -> { open_tasks.where('tasks.due_date <= ? AND tasks.due_date > ?', 1.hour.from_now, Time.current) }
  scope :root_tasks, -> { where(parent_task_id: nil) }
  scope :by_position, -> { order(:position) }
  scope :for_pipeline_items, -> { where.not(pipeline_item_id: nil) }
  scope :assigned_to_user, ->(user) { where(id: Tasks::Assignee.where(user_id: user.id).select(:task_id)) }

  before_validation :inherit_from_parent
  before_validation :apply_default_status, on: :create
  before_validation :sync_status_category
  before_validation :set_depth, if: -> { new_record? || parent_task_id_changed? }
  before_create :assign_number
  before_create :set_default_position
  before_save :track_completion, if: :will_save_change_to_status_category?
  after_destroy :reorder_siblings

  after_create_commit :publish_created
  after_update_commit :publish_updated

  # --- Estado -------------------------------------------------------------

  def open?
    Tasks::OPEN_CATEGORIES.include?(self.class.status_categories[status_category])
  end

  def closed?
    !open?
  end

  def overdue?
    open? && due_date.present? && due_date < Time.current
  end

  def due_soon?
    open? && due_date.present? && due_date <= 1.hour.from_now && due_date > Time.current
  end

  def blocked?
    blockers.open_tasks.exists?
  end

  def due_after_parent?
    parent_task&.due_date.present? && due_date.present? && due_date > parent_task.due_date
  end

  def push_event_data
    { id: id, title: title, reference: reference, space_id: space_id, project_id: project_id,
      pipeline_item_id: pipeline_item_id, status_category: status_category, due_date: due_date&.iso8601 }
  end

  def reference
    "#{space.prefix}-#{number}"
  end

  def days_until_due
    return nil if due_date.blank?

    (due_date.to_date - Date.current).to_i
  end

  # --- Hierarquia ---------------------------------------------------------

  def root_task?
    parent_task_id.nil?
  end

  def has_subtasks?
    subtasks.exists?
  end

  def subtask_count
    subtasks.count
  end

  def ancestors
    path = []
    current = self
    while current.parent_task.present?
      current = current.parent_task
      path << current
    end
    path
  end

  def descendants
    subtasks.flat_map { |st| [st] + st.descendants }
  end

  def siblings
    scope = Task.where(parent_task_id: parent_task_id)
    scope = scope.where(space_id: space_id, pipeline_item_id: pipeline_item_id) if parent_task_id.nil?
    scope.where.not(id: id).order(:position)
  end

  def completion_percentage
    return 100 if category_done?

    counts = subtasks.where.not(status_category: Tasks::CATEGORIES[:cancelled]).group(:status_category).count
    total = counts.values.sum
    return 0 if total.zero?

    ((counts.fetch('done', 0).to_f / total) * 100).round
  end

  # --- Transições ----------------------------------------------------------

  # Conclui a tarefa e as descendentes abertas (o controller exige confirmação quando há abertas).
  def complete!(user = nil)
    done_status = space.default_status_for_category(:done)
    transaction do
      descendants.select(&:open?).each do |d|
        d.actor = user
        d.update!(status: done_status, metadata: (d.metadata || {}).merge('completed_by_id' => user&.id))
      end
      self.actor = user
      update!(status: done_status, metadata: (metadata || {}).merge('completed_by_id' => user&.id))
    end
    true
  end

  def cancel!(user = nil)
    self.actor = user
    update!(status: space.default_status_for_category(:cancelled),
            metadata: (metadata || {}).merge('cancelled_by_id' => user&.id))
  end

  # Reabre só a tarefa (reabrir a mãe não reabre as filhas).
  def reopen!(user = nil)
    self.actor = user
    update!(status: space.default_status_for_category(:todo) || space.default_status)
  end

  def move_to_position(new_position)
    transaction do
      old_position = position
      if new_position > old_position
        siblings.where('position > ? AND position <= ?', old_position, new_position).update_all('position = position - 1')
      else
        siblings.where('position >= ? AND position < ?', new_position, old_position).update_all('position = position + 1')
      end
      update!(position: new_position)
    end
  end

  def move_to_parent(new_parent_id, new_position = nil)
    transaction do
      reorder_siblings if persisted?
      self.parent_task_id = new_parent_id.presence
      self.parent_task = new_parent_id.present? ? Task.find(new_parent_id) : nil
      set_depth
      self.position = new_position || ((Task.where(parent_task_id: parent_task_id).where.not(id: id).maximum(:position) || -1) + 1)
      save!
      update_descendants_depth
    end
    true
  rescue ActiveRecord::RecordInvalid
    false
  end

  # --- Pessoas -------------------------------------------------------------

  def follow!(user)
    return if user.blank?

    Tasks::Follower.find_or_create_by!(task_id: id, user_id: user.id)
  rescue ActiveRecord::RecordNotUnique
    nil
  end

  private

  def inherit_from_parent
    return if parent_task.blank?

    self.space_id = parent_task.space_id
    self.project_id = parent_task.project_id
    self.pipeline_item_id = parent_task.pipeline_item_id
  end

  def apply_default_status
    self.space ||= Tasks::Space.default_space if pipeline_item_id.present?
    self.status ||= space&.default_status(:task)
  end

  def sync_status_category
    self.status_category = status.category if status
  end

  def track_completion
    if category_done?
      self.completed_at ||= Time.current
    else
      self.completed_at = nil
    end
  end

  def assign_number
    self.number ||= space.allocate_number!
  end

  def set_default_position
    return if position.present? && position.positive?

    scope = Task.where(parent_task_id: parent_task_id)
    scope = parent_task_id ? scope : scope.where(space_id: space_id, pipeline_item_id: pipeline_item_id)
    self.position = (scope.maximum(:position) || -1) + 1
  end

  def set_depth
    self.depth = parent_task.present? ? parent_task.depth + 1 : 0
  end

  def reorder_siblings
    parent_id = parent_task_id_was || parent_task_id
    return if parent_id.blank?

    Task.where(parent_task_id: parent_id).where('position > ?', position_was || position)
        .update_all('position = position - 1')
  end

  def update_descendants_depth
    subtasks.each do |child|
      child.update_column(:depth, depth + 1) if child.depth != depth + 1
      child.send(:update_descendants_depth)
    end
  end

  def status_belongs_to_space
    return if status.blank? || space_id.blank?

    errors.add(:status, :invalid) if status.space_id != space_id || !status.scope_task?
  end

  def project_belongs_to_space
    errors.add(:project, :invalid) if project && project.space_id != space_id
  end

  def priority_belongs_to_space
    errors.add(:priority, :invalid) if priority && priority.space_id != space_id
  end

  def parent_task_consistency
    return if parent_task.blank?

    errors.add(:parent_task, 'must belong to the same pipeline item') if parent_task.pipeline_item_id != pipeline_item_id
    errors.add(:parent_task, :invalid) if parent_task.space_id != space_id
  end

  def prevent_circular_hierarchy
    return if parent_task.blank?

    if id.present? && id == parent_task_id
      errors.add(:parent_task, 'cannot be the same as the task')
      return
    end

    current = parent_task
    while current.present?
      if id.present? && current.id == id
        errors.add(:parent_task, 'would create a circular reference')
        return
      end
      current = current.parent_task
    end
  end

  def max_hierarchy_depth
    return if parent_task.blank?

    errors.add(:parent_task, "maximum depth of #{MAX_DEPTH + 1} levels exceeded") if depth > MAX_DEPTH
  end

  def dates_in_order
    return unless start_date && due_date && start_date > due_date

    errors.add(:due_date, 'cannot be before start date')
  end

  def attachment_sizes
    files.each do |f|
      errors.add(:files, 'excede 40 MB') if f.blob.byte_size > MAX_ATTACHMENT_SIZE
    end
  end

  def custom_fields_valid
    return unless will_save_change_to_custom_fields? || will_save_change_to_space_id?
    return if space.blank?

    result = Tasks::CustomFields::Validator.new(space, :task).call(custom_fields || {})
    self.custom_fields = result.values
    result.errors.each { |msg| errors.add(:custom_fields, msg) }
  end

  # --- Eventos ---------------------------------------------------------------

  def publish_created
    follow!(created_by)
    follow!(requester)
    Tasks::Mentions.process(self, self, actor || Current.user) if body.present?
    dispatch('task.created')
    dispatch('pipeline_task.created') if pipeline_item_id.present?
  end

  def publish_updated
    follow!(requester) if saved_change_to_requester_id?
    Tasks::Mentions.process(self, self, actor || Current.user) if saved_change_to_body?
    return unless saved_change_to_status_category? || saved_change_to_status_id?

    dispatch('task.status_changed')
    return if pipeline_item_id.blank?

    legacy = case status_category
             when 'done' then 'pipeline_task.completed'
             when 'cancelled' then 'pipeline_task.cancelled'
             else 'pipeline_task.updated'
             end
    dispatch(legacy)
  end

  def dispatch(event_name)
    Rails.configuration.dispatcher.dispatch(event_name, Time.zone.now, task: self, actor: actor || Current.user)
  end
end
