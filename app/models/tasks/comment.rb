# frozen_string_literal: true

# == Schema Information
#
# Table name: task_comments
#
#  id         :uuid             not null, primary key
#  body       :jsonb            not null
#  body_text  :text
#  deleted_at :datetime
#  edited_at  :datetime
#  created_at :datetime         not null
#  updated_at :datetime         not null
#  author_id  :uuid
#  parent_id  :uuid
#  task_id    :uuid             not null
#
# Indexes
#
#  index_task_comments_on_author_id  (author_id)
#  index_task_comments_on_parent_id  (parent_id)
#  index_task_comments_on_task_id    (task_id)
#
# Foreign Keys
#
#  fk_rails_...  (author_id => users.id) ON DELETE => nullify
#  fk_rails_...  (parent_id => task_comments.id) ON DELETE => cascade
#  fk_rails_...  (task_id => tasks.id) ON DELETE => cascade
#
class Tasks::Comment < ApplicationRecord
  include Tasks::HasRichBody

  MAX_ATTACHMENT_SIZE = 40.megabytes

  belongs_to :task, class_name: '::Task'
  belongs_to :author, class_name: 'User', optional: true
  belongs_to :parent, class_name: 'Tasks::Comment', optional: true
  has_many :replies, class_name: 'Tasks::Comment', foreign_key: :parent_id, dependent: :destroy, inverse_of: :parent
  has_many_attached :files

  validate :one_level_replies
  validate :body_present
  validate :attachment_sizes

  scope :roots, -> { where(parent_id: nil) }

  def deleted?
    deleted_at.present?
  end

  def soft_delete!
    update!(deleted_at: Time.current, body: { 'type' => 'doc', 'content' => [] }, body_text: nil)
    files.purge_later
  end

  private

  def one_level_replies
    return if parent.blank?

    errors.add(:parent, :invalid) if parent.parent_id.present? || parent.task_id != task_id
  end

  def body_present
    return if deleted_at.present? || body_text.present? || files.attached?

    errors.add(:body, :blank)
  end

  def attachment_sizes
    files.each do |f|
      errors.add(:files, :too_large, message: 'excede 40 MB') if f.blob.byte_size > MAX_ATTACHMENT_SIZE
    end
  end
end
