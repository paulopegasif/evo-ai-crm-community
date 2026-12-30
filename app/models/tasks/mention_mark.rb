# frozen_string_literal: true

# == Schema Information
#
# Table name: task_mention_marks
#
#  id          :uuid             not null, primary key
#  source_type :string           not null
#  created_at  :datetime         not null
#  updated_at  :datetime         not null
#  source_id   :uuid             not null
#  user_id     :uuid             not null
#
# Indexes
#
#  index_task_mention_marks_on_user_id  (user_id)
#  index_task_mention_marks_unique      (source_type,source_id,user_id) UNIQUE
#
# Foreign Keys
#
#  fk_rails_...  (user_id => users.id) ON DELETE => cascade
#
class Tasks::MentionMark < ApplicationRecord
  belongs_to :source, polymorphic: true
  belongs_to :user
end
